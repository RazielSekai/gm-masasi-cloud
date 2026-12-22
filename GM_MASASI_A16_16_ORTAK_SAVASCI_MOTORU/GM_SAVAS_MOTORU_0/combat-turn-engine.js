'use strict';
// Saf D&D 5e 2014 tur çözümleyici. İstemci yalnızca NİYET gönderir; zar (roll) ve durum sunucudan gelir.
const E = require('./combatant-engine.v1.js');
const clone = x => JSON.parse(JSON.stringify(x));
const dist = (a, b) => Math.max(Math.abs(a.x - b.x), Math.abs(a.y - b.y)) * 5;
const mod = v => Math.floor((v - 10) / 2);
const up = c => c.hp > 0 && !c.dead;
const fresh = c => ({ action: true, bonus: true, reaction: true, move: c.speed });

function startCombat(list, roll) {
  const actors = {};
  for (const c of clone(list)) actors[c.id] = Object.assign({ temp: 0, conditions: [], saves: { s: 0, f: 0 } }, c, { turn: fresh(c), init: roll(20) + mod(c.abilities.dex) });
  const order = Object.values(actors).sort((a, b) => b.init - a.init || b.abilities.dex - a.abilities.dex || a.id.localeCompare(b.id)).map(c => c.id);
  return { round: 1, i: 0, order, actors, done: [], pending: null, winner: null };
}

function damage(s, t, amount, type, crit, roll, log) {
  const res = E.resolveIncomingDamageWithDefense({ resistances: t.resist || [], immunities: t.immune || [], vulnerabilities: t.vuln || [], allDamageResistance: false }, [{ type, amount }]).total;
  const soak = Math.min(t.temp, res), rest = res - soak, before = t.hp;
  t.temp -= soak;
  log.push(`${t.name}: ${amount} ${type} → ${res} hasar (direnç/bağışıklık/zaafiyet), geçici Can ${soak}.`);
  if (!res) return;
  if (before === 0) {
    if (rest >= t.maxHp) t.dead = true; else if (rest) { t.saves.f += crit ? 2 : 1; t.stable = false; if (t.saves.f >= 3) t.dead = true; }
    return;
  }
  t.hp = Math.max(0, before - rest);
  if (!t.hp) {
    t.concentrating = null;
    if (t.side !== 'party' || rest - before >= t.maxHp) t.dead = true;
    log.push(`${t.name} ${t.dead ? 'öldü' : 'bilinçsiz; ölüm kurtarmaları başlar'}.`);
  } else if (t.concentrating) s.pending = { actorId: t.id, dc: Math.max(10, Math.floor(res / 2)) };
}

function act(state, a, auth, roll) {
  const no = code => ({ ok: false, code, state, log: [] });
  if (state.winner) return no('SAVAS_BITTI');
  if (!a.id) return no('KIMLIK_GEREKLI');
  if (state.done.includes(a.id)) return no('TEKRAR');
  const s = clone(state), me = s.actors[a.actorId], log = [];
  if (!me) return no('AKTOR_YOK');
  if (auth.role !== 'gm' && (auth.actorId !== me.id || me.side !== 'party')) return no('YETKISIZ');
  if (s.pending) {
    if (a.type !== 'concentration_save' || me.id !== s.pending.actorId) return no('ONCE_KONSANTRASYON');
    const total = roll(20) + mod(me.abilities.con) + (me.conSaveProf || 0);
    log.push(`${me.name} konsantrasyon: ${total} / DC ${s.pending.dc}.`);
    if (total < s.pending.dc) me.concentrating = null;
    s.pending = null;
  } else {
    if (s.order[s.i] !== me.id) return no('SIRA_SENDE_DEGIL');
    const dying = me.side === 'party' && me.hp === 0 && !me.dead && !me.stable;
    if (dying && !me.saved && a.type !== 'death_save') return no('ONCE_OLUM_KURTARMASI');
    if (!up(me) && !['death_save', 'end_turn'].includes(a.type)) return no('EYLEM_YAPAMAZ');
    if (a.type === 'attack') {
      const t = s.actors[a.targetId], w = (me.attacks || []).find(x => x.id === a.attackId);
      if (!me.turn.action) return no('EYLEM_HARCANDI');
      if (!t || t.dead || t.side === me.side || !w) return no('GECERSIZ_HEDEF');
      const d = dist(me, t);
      if (d > (w.long || w.range)) return no('MENZIL_DISI');
      const down = t.hp === 0, has = (c, k) => c.conditions.includes(k);
      const adv = !!(down || has(t, 'restrained') || has(t, 'stunned') || has(t, 'paralyzed') || (has(t, 'prone') && d <= 5));
      const dis = !!(t.dodging || d > w.range || has(me, 'poisoned') || has(me, 'restrained') || has(me, 'prone') || (has(t, 'prone') && d > 5) || (w.ranged && Object.values(s.actors).some(o => o.side !== me.side && up(o) && dist(me, o) <= 5)));
      let die = roll(20);
      if (adv !== dis) { const e = roll(20); die = adv ? Math.max(die, e) : Math.min(die, e); }
      const total = die + w.toHit, crit = die === 20 || (die !== 1 && total >= t.ac && d <= 5 && (down || has(t, 'paralyzed')));
      const hit = die !== 1 && (die === 20 || total >= t.ac);
      me.turn.action = false;
      log.push(`${me.name} → ${t.name}: d20 ${die}${adv !== dis ? (adv ? ' (avantaj)' : ' (dezavantaj)') : ''} + ${w.toHit} = ${total}; ${hit ? (crit ? 'KRİTİK' : 'isabet') : 'ıska'}.`);
      if (hit) {
        let amount = w.bonus || 0;
        for (let n = 0; n < w.dice[0] * (crit ? 2 : 1); n++) amount += roll(w.dice[1]);
        damage(s, t, Math.max(0, amount), w.type, crit, roll, log);
      }
    } else if (a.type === 'move') {
      const to = a.to;
      if (!to || !Number.isInteger(to.x) || !Number.isInteger(to.y)) return no('GECERSIZ_HEDEF');
      const d = dist(me, to);
      if (d > me.turn.move || ['restrained', 'grappled', 'paralyzed', 'stunned'].some(k => me.conditions.includes(k))) return no('HAREKET_YETMEZ');
      if (Object.values(s.actors).some(o => o.id !== me.id && !o.dead && o.x === to.x && o.y === to.y)) return no('KARE_DOLU');
      me.x = to.x; me.y = to.y; me.turn.move -= d; log.push(`${me.name} ${d} fit hareket etti.`);
    } else if (a.type === 'dodge') {
      if (!me.turn.action) return no('EYLEM_HARCANDI');
      me.turn.action = false; me.dodging = true; log.push(`${me.name} Kaçınma eylemi kullandı.`);
    } else if (a.type === 'death_save') {
      if (!dying || me.saved) return no('GEREKMIYOR');
      const r = roll(20); me.saved = true;
      if (r === 20) { me.hp = 1; me.saves = { s: 0, f: 0 }; }
      else if (r >= 10) me.saves.s++; else me.saves.f += r === 1 ? 2 : 1;
      if (me.saves.f >= 3) me.dead = true;
      if (me.saves.s >= 3) me.stable = true;
      log.push(`${me.name} ölüm kurtarması: ${r} (başarı ${me.saves.s}, başarısızlık ${me.saves.f}).`);
    } else if (a.type === 'end_turn') {
      do { s.i = (s.i + 1) % s.order.length; if (!s.i) s.round++; } while (s.actors[s.order[s.i]].dead);
      const next = s.actors[s.order[s.i]];
      next.turn = fresh(next); next.dodging = false; next.saved = false;
      log.push(`Round ${s.round}: sıra ${next.name}.`);
    } else return no('BILINMEYEN_EYLEM');
  }
  s.done.push(a.id);
  const alive = side => Object.values(s.actors).some(c => c.side === side && up(c));
  if (!alive('enemy')) s.winner = 'party'; else if (!alive('party')) s.winner = 'enemy';
  if (s.winner) s.pending = null;
  return { ok: true, state: s, log };
}

// Taktik yalnızca NİYET seçer; sonucu act() belirler.
function chooseNpcAction(s, id) {
  const me = s.actors[s.order[s.i]], base = { id, actorId: me.id };
  if (s.pending) return { id, actorId: s.pending.actorId, type: 'concentration_save' };
  if (!up(me)) return { ...base, type: 'end_turn' };
  const foes = Object.values(s.actors).filter(c => c.side !== me.side && up(c)).sort((a, b) => (b.concentrating ? 1 : 0) - (a.concentrating ? 1 : 0) || a.hp - b.hp || dist(me, a) - dist(me, b));
  const healthyAlly = Object.values(s.actors).some(c => c.id !== me.id && c.side === me.side && up(c) && c.hp > c.maxHp / 4);
  if (me.turn.action && healthyAlly && me.hp <= me.maxHp / 4 && foes.some(f => dist(me, f) <= 5)) return { ...base, type: 'dodge' };
  if (me.turn.action) for (const t of foes) { const w = me.attacks.find(x => dist(me, t) <= x.range); if (w) return { ...base, type: 'attack', targetId: t.id, attackId: w.id }; }
  if (me.turn.action && me.turn.move) {
    // Cesetler/yoldaşlar düz hattı kapatabilir: menzildeki TÜM boş kareler taranır, hedefe en yakını seçilir.
    const t = foes[0], n = me.turn.move / 5, taken = o => Object.values(s.actors).some(c => c.id !== me.id && !c.dead && c.x === o.x && c.y === o.y);
    let best = null;
    for (let dx = -n; dx <= n; dx++) for (let dy = -n; dy <= n; dy++) {
      const to = { x: me.x + dx, y: me.y + dy }, k = dist(to, t) * 100 + dist(me, to);
      if (dist(to, t) < dist(me, t) && !taken(to) && (!best || k < best.k)) best = { to, k };
    }
    if (best) return { ...base, type: 'move', to: best.to };
  }
  return { ...base, type: 'end_turn' };
}
module.exports = { startCombat, act, chooseNpcAction, dist };
