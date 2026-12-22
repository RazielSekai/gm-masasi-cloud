'use strict';
// Saf D&D 5e 2014 tur çözümleyici. İstemci yalnızca NİYET gönderir; zar (roll) ve durum sunucudan gelir.
const E = require('./combatant-engine.v1.js');
const clone = x => JSON.parse(JSON.stringify(x));
const dist = (a, b) => Math.max(Math.abs(a.x - b.x), Math.abs(a.y - b.y)) * 5;
const mod = v => Math.floor((v - 10) / 2);
const up = c => c.hp > 0 && !c.dead && !c.removed;
const fresh = c => ({ action: true, bonus: true, reaction: true, move: c.speed });

const INCAP = ['incapacitated', 'paralyzed', 'petrified', 'stunned', 'unconscious'];
const IMMOBILE = ['grappled', 'restrained', 'paralyzed', 'petrified', 'stunned', 'unconscious', 'surprised'];
const has = (c, ...k) => k.some(x => c.conditions.includes(x));
const incap = c => c.hp === 0 || has(c, ...INCAP);
const status = c => c.removed ? 'removed' : c.dead ? 'dead' : c.hp > 0 ? (has(c, 'unconscious') ? 'unconscious' : 'conscious') : c.stable ? 'stable' : 'dying';
const present = c => !c.dead && !c.removed;
const int = (v, lo, hi = 1e6) => Number.isInteger(v) && v >= lo && v <= hi;
const str = v => typeof v === 'string' && v.trim() !== '' && v !== '__proto__';
const KEYS = ['id', 'actorId', 'type', 'targetId', 'attackId', 'to', 'targets', 'amount', 'fail'];
class Reject extends Error {}

function checkActor(c) {
  if (!c || !str(c.id) || !str(c.name) || !['party', 'enemy'].includes(c.side) || !int(c.maxHp, 1) || !int(c.hp, 0, c.maxHp) || !int(c.ac, 0, 40) || !int(c.speed, 0) || !int(c.x, -1e4, 1e4) || !int(c.y, -1e4, 1e4)
    || !c.abilities || !int(c.abilities.dex, 1, 30) || !int(c.abilities.con, 1, 30) || !int(c.temp ?? 0, 0) || !Array.isArray(c.conditions ?? []) || !(c.conditions ?? []).every(k => k === 'surprised' || E.CONDITION_IDS.includes(k))
    || !Array.isArray(c.attacks) || !c.attacks.every(w => w && str(w.id) && int(w.toHit, -20, 40) && Array.isArray(w.dice) && int(w.dice[0], 0, 100) && int(w.dice[1], 2, 100) && int(w.range, 0) && str(w.type))) throw new Reject('GECERSIZ_SAVASCI');
}
function checkState(s) {
  if (!s || !s.actors || !Array.isArray(s.order) || !s.order.length || new Set(s.order).size !== s.order.length || Object.keys(s.actors).length !== s.order.length
    || !s.order.every(id => Object.hasOwn(s.actors, id) && s.actors[id].id === id) || !int(s.i, 0, s.order.length - 1) || !int(s.round, 1) || !Array.isArray(s.done) || !Array.isArray(s.pending)) throw new Reject('GECERSIZ_DURUM');
  Object.values(s.actors).forEach(checkActor);
}
// Proje politikası (2014 kuralı değil): ölüm kurtarması süren parti üyesi varken savaş kendiliğinden bitmez.
function settle(s) {
  const all = Object.values(s.actors);
  for (const c of all) if (incap(c) || !present(c)) { c.concentrating = null; s.pending = s.pending.filter(p => p.kind !== 'concentration' || p.actorId !== c.id); }
  if (s.winner) return;
  const enemy = all.some(c => c.side === 'enemy' && present(c) && c.hp > 0);
  const party = all.some(c => c.side === 'party' && present(c) && (c.hp > 0 || !c.stable));
  if (!enemy || !party) { s.winner = enemy ? 'enemy' : party ? 'party' : 'none'; s.pending = []; }
}

// roll ve verifyAuth sunucuda enjekte edilir; istemciden gelen zar/rol kabul edilmez.
function createCombat({ roll, verifyAuth }) {
  if (typeof roll !== 'function' || typeof verifyAuth !== 'function') throw new Error('roll ve verifyAuth zorunlu');
  const die = n => { const v = roll(n); if (!int(v, 1, n)) throw new Reject('ZAR_GECERSIZ'); return v; };

  function startCombat(list) {
    if (!Array.isArray(list) || !list.length) throw new Reject('BOS_SAVAS');
    const actors = {};
    for (const raw of clone(list)) {
      checkActor(raw);
      if (Object.hasOwn(actors, raw.id)) throw new Reject('YINELENEN_KIMLIK');
      const c = Object.assign({ temp: 0, conditions: [] }, raw, { saves: { s: 0, f: 0 } });
      actors[c.id] = Object.assign(c, { turn: fresh(c), init: die(20) + mod(c.abilities.dex) });
    }
    const order = Object.values(actors).sort((a, b) => b.init - a.init || b.abilities.dex - a.abilities.dex || a.id.localeCompare(b.id)).map(c => c.id);
    const s = { round: 1, i: 0, order, actors, done: [], pending: [], winner: null };
    settle(s);
    return s;
  }

  function damage(s, t, amount, type, crit, log, eventId) {
    const res = E.resolveIncomingDamageWithDefense({ resistances: t.resist || [], immunities: t.immune || [], vulnerabilities: t.vuln || [], allDamageResistance: has(t, 'petrified') }, [{ type, amount }]).total;
    const soak = Math.min(t.temp, res), rest = res - soak, before = t.hp;
    t.temp -= soak;
    log.push(`${t.name}: ${amount} ${type} → ${res} hasar, geçici Can ${soak}.`);
    if (!res) return;
    const fail = () => { t.stable = false; t.saves.f += crit ? 2 : 1; if (t.saves.f >= 3) t.dead = true; };
    if (before === 0) {
      if (rest >= t.maxHp) t.dead = true;
      else if (rest) fail();
      else s.pending.push({ kind: 'temp_ruling', actorId: t.id, eventId, crit });
      return;
    }
    t.hp = Math.max(0, before - rest);
    if (!t.hp) {
      if (t.side !== 'party' || rest - before >= t.maxHp) t.dead = true;
      else { t.saves = { s: 0, f: 0 }; t.stable = false; if (!has(t, 'prone')) t.conditions.push('prone'); if (s.order[s.i] === t.id) t.saved = true; }
      log.push(`${t.name} ${t.dead ? 'öldü' : 'bilinçsiz'}.`);
    } else if (t.concentrating) s.pending.push({ kind: 'concentration', actorId: t.id, eventId, damage: res, dc: Math.max(10, Math.floor(res / 2)) });
  }

  function attack(s, me, a, log) {
    const t = Object.hasOwn(s.actors, a.targetId) ? s.actors[a.targetId] : null, w = me.attacks.find(x => x.id === a.attackId);
    if (!me.turn.action) throw new Reject('EYLEM_HARCANDI');
    if (!t || !present(t) || t.side === me.side || !w) throw new Reject('GECERSIZ_HEDEF');
    const d = dist(me, t);
    if (d > (w.long || w.range)) throw new Reject('MENZIL_DISI');
    const down = t.hp === 0 || has(t, 'unconscious'), prone = down || has(t, 'prone');
    const adv = down || has(t, 'restrained', 'stunned', 'paralyzed', 'petrified', 'blinded') || has(me, 'invisible') || (prone && d <= 5);
    const dodge = t.dodging && !incap(t) && !has(t, 'grappled', 'restrained') && t.speed > 0;
    const dis = !!dodge || d > w.range || has(me, 'poisoned', 'restrained', 'prone', 'blinded') || has(t, 'invisible') || (prone && d > 5)
      || (!!w.ranged && Object.values(s.actors).some(o => o.side !== me.side && present(o) && !incap(o) && dist(me, o) <= 5));
    let r = die(20);
    if (adv !== dis) { const e = die(20); r = adv ? Math.max(r, e) : Math.min(r, e); }
    const total = r + w.toHit, hit = r !== 1 && (r === 20 || total >= t.ac);
    const crit = hit && (r === 20 || (d <= 5 && (down || has(t, 'paralyzed'))));
    me.turn.action = false;
    log.push(`${me.name} → ${t.name}: d20 ${r} + ${w.toHit} = ${total}; ${hit ? (crit ? 'KRİTİK' : 'isabet') : 'ıska'}.`);
    if (!hit) return;
    let amount = w.bonus || 0;
    for (let n = 0; n < w.dice[0] * (crit ? 2 : 1); n++) amount += die(w.dice[1]);
    damage(s, t, Math.max(0, amount), w.type, crit, log, a.id);
  }

  function resolve(s, me, a, who, log) {
    const gm = who.role === 'gm';
    const target = id => { if (!Object.hasOwn(s.actors, id) || !present(s.actors[id])) throw new Reject('GECERSIZ_HEDEF'); return s.actors[id]; };
    if (s.pending.length) {
      const at = s.pending.findIndex(p => p.actorId === me.id);
      const p = s.pending[at];
      if (p && p.kind === 'concentration' && a.type === 'concentration_save') {
        const total = die(20) + mod(me.abilities.con) + (me.conSaveProf || 0);
        log.push(`${me.name} konsantrasyon (${p.eventId}): ${total} / DC ${p.dc}.`);
        s.pending.splice(at, 1);
        if (total < p.dc) { me.concentrating = null; s.pending = s.pending.filter(q => q.kind !== 'concentration' || q.actorId !== me.id); }
        return;
      }
      if (p && p.kind === 'temp_ruling' && a.type === 'ruling' && gm && typeof a.fail === 'boolean') {
        s.pending.splice(at, 1);
        if (a.fail) { me.stable = false; me.saves.f += p.crit ? 2 : 1; if (me.saves.f >= 3) me.dead = true; }
        log.push(`GM hükmü: geçici Canın emdiği hasar ${a.fail ? 'başarısızlık sayıldı' : 'sayılmadı'}.`);
        return;
      }
      throw new Reject('BEKLEYEN_COZUM_VAR');
    }
    // GM işlemleri (sıra beklemez)
    if (['damage', 'heal', 'remove'].includes(a.type)) {
      if (!gm) throw new Reject('YETKISIZ');
      if (a.type === 'remove') { target(a.targetId).removed = true; }
      else if (a.type === 'heal') {
        const t = target(a.targetId);
        if (!int(a.amount, 1)) throw new Reject('GECERSIZ_MIKTAR');
        t.hp = Math.min(t.maxHp, t.hp + a.amount); t.saves = { s: 0, f: 0 }; t.stable = false; t.saved = false;
        log.push(`${t.name} iyileşti: ${t.hp}/${t.maxHp}.`);
      } else {
        if (!Array.isArray(a.targets) || !a.targets.length || new Set(a.targets.map(x => x && x.targetId)).size !== a.targets.length) throw new Reject('GECERSIZ_HEDEF');
        for (const x of a.targets) { if (!x || !int(x.amount, 0) || !str(x.type)) throw new Reject('GECERSIZ_MIKTAR'); damage(s, target(x.targetId), x.amount, x.type, false, log, a.id); }
      }
    } else {
      if (s.order[s.i] !== me.id) throw new Reject('SIRA_SENDE_DEGIL');
      const dying = present(me) && me.side === 'party' && me.hp === 0 && !me.stable;
      if (dying && !me.saved && a.type !== 'death_save') throw new Reject('ONCE_OLUM_KURTARMASI');
      if (a.type === 'death_save') {
        if (!dying || me.saved) throw new Reject('GEREKMIYOR');
        const r = die(20); me.saved = true;
        if (r === 20) { me.hp = 1; me.saves = { s: 0, f: 0 }; }
        else if (r >= 10) me.saves.s++; else me.saves.f += r === 1 ? 2 : 1;
        log.push(`${me.name} ölüm kurtarması: ${r} (başarı ${me.saves.s}, başarısızlık ${me.saves.f}).`);
        if (me.saves.f >= 3) me.dead = true;
        else if (me.saves.s >= 3) { me.stable = true; me.saves = { s: 0, f: 0 }; }
      } else if (a.type === 'end_turn') {
        me.conditions = me.conditions.filter(c => c !== 'surprised');
        do { s.i = (s.i + 1) % s.order.length; if (!s.i) s.round++; } while (!present(s.actors[s.order[s.i]]));
        const next = s.actors[s.order[s.i]];
        next.turn = fresh(next); next.dodging = false; next.saved = false;
        log.push(`Round ${s.round}: sıra ${next.name}.`);
      } else {
        if (!present(me) || me.hp === 0 || has(me, 'unconscious', 'surprised')) throw new Reject('EYLEM_YAPAMAZ');
        if (a.type === 'move') {
          const to = a.to;
          if (!to || !int(to.x, -1e4, 1e4) || !int(to.y, -1e4, 1e4)) throw new Reject('GECERSIZ_HEDEF');
          const d = dist(me, to), cost = has(me, 'prone') ? d * 2 : d;
          if (!d || cost > me.turn.move || has(me, ...IMMOBILE)) throw new Reject('HAREKET_YETMEZ');
          if (Object.values(s.actors).some(o => o.id !== me.id && present(o) && o.x === to.x && o.y === to.y)) throw new Reject('KARE_DOLU');
          me.x = to.x; me.y = to.y; me.turn.move -= cost; log.push(`${me.name} ${d} fit hareket etti.`);
        } else if (a.type === 'stand') {
          const cost = Math.floor(me.speed / 2);
          if (!has(me, 'prone') || !me.speed || cost > me.turn.move || has(me, ...IMMOBILE)) throw new Reject('HAREKET_YETMEZ');
          me.turn.move -= cost; me.conditions = me.conditions.filter(c => c !== 'prone'); log.push(`${me.name} ayağa kalktı.`);
        } else {
          if (incap(me)) throw new Reject('EYLEM_YAPAMAZ');
          if (a.type === 'attack') attack(s, me, a, log);
          else if (a.type === 'dodge') {
            if (!me.turn.action) throw new Reject('EYLEM_HARCANDI');
            me.turn.action = false; me.dodging = true; log.push(`${me.name} Kaçınma kullandı.`);
          } else throw new Reject('BILINMEYEN_EYLEM');
        }
      }
    }
  }

  function act(state, a, auth) {
    const no = code => ({ ok: false, code, state, log: [] });
    try {
      checkState(state);
      if (state.winner) return no('SAVAS_BITTI');
      if (!a || !str(a.id)) return no('KIMLIK_GEREKLI');
      if (Object.keys(a).some(k => !KEYS.includes(k))) return no('ALAN_YASAK');
      if (state.done.includes(a.id)) return no('TEKRAR');
      const who = auth && verifyAuth(auth);
      if (!who || !['gm', 'player'].includes(who.role)) return no('YETKISIZ');
      if (!Object.hasOwn(state.actors, a.actorId)) return no('AKTOR_YOK');
      const s = clone(state), me = s.actors[a.actorId], log = [];
      if (who.role === 'player' && (who.actorId !== me.id || me.side !== 'party')) return no('YETKISIZ');
      resolve(s, me, a, who, log);
      s.done.push(a.id); settle(s);
      return { ok: true, state: s, log };
    } catch (e) { if (e instanceof Reject) return no(e.message); throw e; }
  }
  return { startCombat, act, chooseNpcAction };
}
// Taktik yalnızca NİYET seçer; sonucu act() belirler.
function chooseNpcAction(s, id) {
  const me = s.actors[s.order[s.i]], base = { id, actorId: me.id };
  const p = s.pending[0];
  if (p) return p.kind === 'concentration' ? { id, actorId: p.actorId, type: 'concentration_save' } : null; // hüküm yalnızca GM'indir
  if (!present(me) || me.hp === 0 || incap(me) || has(me, 'surprised')) return { ...base, type: 'end_turn' };
  if (has(me, 'prone') && me.turn.move >= Math.floor(me.speed / 2) && me.speed && !has(me, ...IMMOBILE)) return { ...base, type: 'stand' };
  const foes = Object.values(s.actors).filter(c => c.side !== me.side && up(c)).sort((a, b) => (b.concentrating ? 1 : 0) - (a.concentrating ? 1 : 0) || a.hp - b.hp || dist(me, a) - dist(me, b));
  const healthyAlly = Object.values(s.actors).some(c => c.id !== me.id && c.side === me.side && up(c) && c.hp > c.maxHp / 4);
  if (me.turn.action && healthyAlly && me.hp <= me.maxHp / 4 && foes.some(f => dist(me, f) <= 5)) return { ...base, type: 'dodge' };
  if (me.turn.action) for (const t of foes) { const w = me.attacks.find(x => dist(me, t) <= x.range); if (w) return { ...base, type: 'attack', targetId: t.id, attackId: w.id }; }
  if (me.turn.action && me.turn.move && foes.length && !has(me, ...IMMOBILE, 'prone')) {
    // Cesetler/yoldaşlar düz hattı kapatabilir: menzildeki TÜM boş kareler taranır, hedefe en yakını seçilir.
    const t = foes[0], n = me.turn.move / 5, taken = o => Object.values(s.actors).some(c => c.id !== me.id && present(c) && c.x === o.x && c.y === o.y);
    let best = null;
    for (let dx = -n; dx <= n; dx++) for (let dy = -n; dy <= n; dy++) {
      const to = { x: me.x + dx, y: me.y + dy }, k = dist(to, t) * 100 + dist(me, to);
      if (dist(to, t) < dist(me, t) && !taken(to) && (!best || k < best.k)) best = { to, k };
    }
    if (best) return { ...base, type: 'move', to: best.to };
  }
  return { ...base, type: 'end_turn' };
}
module.exports = { createCombat, dist, status };
