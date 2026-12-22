const test = require('node:test'), assert = require('node:assert/strict');
const { createCombat, status } = require('./combat-turn-engine.js');
const mk = (id, side, x, o) => Object.assign({ id, name: id, side, x, y: 0, hp: 20, maxHp: 20, ac: 13, speed: 30, abilities: { dex: side === 'party' ? 16 : 10, con: 14 }, attacks: [{ id: 'k', toHit: 5, dice: [1, 8], bonus: 3, type: 'slashing', range: 5 }] }, o);
const gm = {}, me = {}, other = {}, who = new Map([[gm, { role: 'gm' }], [me, { role: 'player', actorId: 'oyuncu' }], [other, { role: 'player', actorId: 'dost' }]]);
const make = roll => createCombat({ roll, verifyAuth: a => who.get(a) });
const q = [], C = make(() => q.shift()), dice = (...v) => q.splice(0, q.length, ...v);
const two = (p, e) => { dice(15, 5); return C.startCombat([mk('oyuncu', 'party', 0, p), mk('ork', 'enemy', 1, e)]); };
const atk = id => ({ id, actorId: 'oyuncu', type: 'attack', targetId: 'ork', attackId: 'k' });
const ok = (s, a, auth = gm) => { const r = C.act(s, a, auth); assert.ok(r.ok, r.code); return r.state; };
const no = (s, a, code, auth = gm) => { const before = JSON.stringify(s); assert.equal(C.act(s, a, auth).code, code); assert.equal(JSON.stringify(s), before); };
const trio = () => { dice(15, 5, 2); return C.startCombat([mk('oyuncu', 'party', 0, { concentrating: 'a' }), mk('ork', 'enemy', 1), mk('dost', 'party', 2, { concentrating: 'b' })]); };
const hit = (s, amount, id = 'h' + amount, t = 'oyuncu') => ok(s, { id, actorId: 'ork', type: 'damage', targets: [{ targetId: t, amount, type: 'fire' }] });

test('yetki, kimlik taklidi, alan ve tekrar; ret state değiştirmez', () => {
  const s = two();
  no(s, atk('1'), 'YETKISIZ', { role: 'gm' });
  no(s, atk('1'), 'YETKISIZ', other);
  no(s, { ...atk('1'), roll: 20 }, 'ALAN_YASAK', me);
  no(s, { id: '1', actorId: 'oyuncu', type: 'heal', targetId: 'oyuncu', amount: 5 }, 'YETKISIZ', me);
  no(two({}, { x: 3 }), atk('1'), 'MENZIL_DISI', me);
  dice(10, 4); const t = ok(s, atk('a'), me);
  assert.equal(t.actors.ork.hp, 13);
  no(t, atk('a'), 'TEKRAR', me); no(t, atk('b'), 'EYLEM_HARCANDI', me);
});
test('bozuk zar, boş liste, yinelenen kimlik, bozuk durum', () => {
  const s = two();
  for (const bad of [[0], [21], [1.5], [10, 9], []]) { dice(...bad); no(s, atk('z'), 'ZAR_GECERSIZ', me); }
  assert.throws(() => C.startCombat([]), /BOS_SAVAS/);
  dice(1, 1); assert.throws(() => C.startCombat([mk('a', 'party', 0), mk('a', 'enemy', 1)]), /YINELENEN_KIMLIK/);
  assert.throws(() => C.startCombat([mk('', 'party', 0)]), /GECERSIZ_SAVASCI/);
  no({ ...s, order: ['yok'] }, atk('1'), 'GECERSIZ_DURUM', me);
});
test('kritik, direnç, geçici Can', () => {
  let k = two(); dice(20, 4, 5); assert.equal(ok(k, atk('a'), me).actors.ork.hp, 8);
  k = two({}, { resist: ['slashing'] }); dice(10, 4); assert.equal(ok(k, atk('a'), me).actors.ork.hp, 17);
  const t = hit(two({ temp: 5 }), 8).actors.oyuncu; assert.deepEqual([t.temp, t.hp], [0, 17]);
});
const down = () => ok(ok(hit(two(), 20), { id: 'te', actorId: 'oyuncu', type: 'end_turn' }, me), { id: 'to', actorId: 'ork', type: 'end_turn' });
test('kendi turunda düşen o tur kurtarma atmaz', () => no(hit(two(), 20), { id: 'd', actorId: 'oyuncu', type: 'death_save' }, 'GEREKMIYOR', me));
test('tüm parti 0 Can iken savaş sürer; 3 başarı dengeler, sonra biter', () => {
  let s = down();
  assert.equal(status(s.actors.oyuncu), 'dying'); assert.equal(s.winner, null);
  no(s, { id: 'e', actorId: 'oyuncu', type: 'end_turn' }, 'ONCE_OLUM_KURTARMASI', me);
  for (const n of [1, 2, 3]) {
    dice(12); s = ok(s, { id: 'd' + n, actorId: 'oyuncu', type: 'death_save' }, me);
    if (n < 3) { s = ok(s, { id: 'e' + n, actorId: 'oyuncu', type: 'end_turn' }, me); s = ok(s, { id: 'o' + n, actorId: 'ork', type: 'end_turn' }); }
  }
  assert.equal(status(s.actors.oyuncu), 'stable'); assert.deepEqual(s.actors.oyuncu.saves, { s: 0, f: 0 }); assert.equal(s.winner, 'enemy');
});
test('0 Can hasarı, kritik iki başarısızlık, üç başarısızlık, artık hasar, doğal 1 ve 20', () => {
  let s = down();
  assert.equal(hit(s, 1).actors.oyuncu.saves.f, 1);
  s.actors.ork.turn.action = true; s.i = 1; dice(10, 15, 1, 1);
  const c = ok(s, { id: 'k', actorId: 'ork', type: 'attack', targetId: 'oyuncu', attackId: 'k' });
  assert.equal(c.actors.oyuncu.saves.f, 2); assert.equal(status(hit(c, 1).actors.oyuncu), 'dead');
  assert.equal(status(hit(two(), 40).actors.oyuncu), 'dead');
  assert.equal(status(hit(hit(two(), 20), 20, 'm').actors.oyuncu), 'dead');
  const d = down(); dice(1); assert.equal(ok(d, { id: 'n', actorId: 'oyuncu', type: 'death_save' }, me).actors.oyuncu.saves.f, 2);
  dice(20); const u = ok(d, { id: 'n', actorId: 'oyuncu', type: 'death_save' }, me).actors.oyuncu; assert.equal(u.hp, 1); assert.deepEqual(u.saves, { s: 0, f: 0 });
});
test('iyileştirme sayaçları sıfırlar; 0 Can geçici Can emilimi GM hükmü bekler', () => {
  let s = hit(hit(two(), 20), 1);
  const h = ok(s, { id: 'i', actorId: 'ork', type: 'heal', targetId: 'oyuncu', amount: 3 });
  assert.deepEqual(h.actors.oyuncu.saves, { s: 0, f: 0 }); assert.equal(h.actors.oyuncu.hp, 3);
  s.actors.oyuncu.temp = 5; s = hit(s, 2, 't');
  no(s, { id: 'x', actorId: 'ork', type: 'end_turn' }, 'BEKLEYEN_COZUM_VAR');
  no(s, { id: 'x', actorId: 'oyuncu', type: 'ruling', fail: true }, 'BEKLEYEN_COZUM_VAR', me);
  assert.equal(ok(s, { id: 'r', actorId: 'oyuncu', type: 'ruling', fail: false }).actors.oyuncu.saves.f, 1);
});
test('birden çok konsantrasyon kuyruğu; DC, sahiplik, başarı ve başarısızlık', () => {
  assert.equal(hit(trio(), 1).pending.length, 1);
  let s = ok(trio(), { id: 'alan', actorId: 'ork', type: 'damage', targets: [{ targetId: 'oyuncu', amount: 8, type: 'fire' }, { targetId: 'dost', amount: 19, type: 'fire' }] });
  assert.deepEqual(s.pending.map(p => [p.actorId, p.dc, p.eventId]), [['oyuncu', 10, 'alan'], ['dost', 10, 'alan']]);
  const save = (actorId, id) => ({ id, actorId, type: 'concentration_save' });
  no(s, save('dost', 'c'), 'YETKISIZ', me);
  dice(15); s = ok(s, save('dost', 'c1'), other); assert.equal(s.actors.dost.concentrating, 'b'); assert.equal(s.pending.length, 1);
  dice(2); s = ok(s, save('oyuncu', 'c2'), me); assert.equal(s.actors.oyuncu.concentrating, null); assert.equal(s.pending.length, 0);
  const big = two({ concentrating: 'a', maxHp: 80, hp: 80 }); assert.equal(hit(big, 30).pending[0].dc, 15);
});
test('durumlar eylem ve hareketi engeller', () => {
  const move = { id: 'm', actorId: 'oyuncu', type: 'move', to: { x: 0, y: 1 } };
  for (const c of ['stunned', 'paralyzed', 'petrified', 'unconscious', 'surprised']) { const s = two({ conditions: [c] }); no(s, atk('1'), 'EYLEM_YAPAMAZ', me); assert.ok(!C.act(s, move, me).ok, c); }
  no(two({ conditions: ['incapacitated'] }), atk('1'), 'EYLEM_YAPAMAZ', me);
  for (const c of ['grappled', 'restrained']) no(two({ conditions: [c] }), move, 'HAREKET_YETMEZ', me);
  let s = ok(two({ conditions: ['prone'] }), move, me); assert.equal(s.actors.oyuncu.turn.move, 20);
  s = ok(s, { id: 's', actorId: 'oyuncu', type: 'stand' }, me); assert.equal(s.actors.oyuncu.turn.move, 5);
  const par = two({}, { conditions: ['paralyzed'] }); dice(10, 10, 4, 4); assert.equal(ok(par, atk('p'), me).actors.ork.hp, 9);
});
test('bitiş: düşman yoksa parti kazanır; çıkarılan aktör sayılmaz', () => {
  assert.equal(hit(two(), 20, 'w', 'ork').winner, 'party');
  assert.equal(ok(two(), { id: 'r', actorId: 'ork', type: 'remove', targetId: 'ork' }).winner, 'party');
});
test('çok turlu uçtan uca savaşlar biter (200 tohum, tekrar edilebilir)', () => {
  const run = seed => {
    const roll = n => { seed = (seed * 48271) % 2147483647; return 1 + seed % n; };
    const C = make(roll);
    let s = C.startCombat([mk('a', 'party', 0), mk('b', 'party', 1), mk('x', 'enemy', 9), mk('y', 'enemy', 10)]), n = 0;
    while (!s.winner && n < 600) {
      const cur = s.actors[s.order[s.i]];
      const a = !s.pending.length && cur.side === 'party' && cur.hp === 0 && !cur.dead && !cur.stable && !cur.saved ? { id: 'n' + n, actorId: cur.id, type: 'death_save' } : C.chooseNpcAction(s, 'n' + n);
      const r = C.act(s, a, gm); assert.ok(r.ok, r.code); s = r.state; n++;
    }
    assert.ok(s.winner, 'bitmedi ' + seed + ' ' + s.round + ' ' + Object.values(s.actors).map(c => [c.id, c.hp, c.x, c.y, c.dead, c.stable, c.saves.s, c.saves.f]).join(' | ')); return JSON.stringify(s);
  };
  for (let i = 1; i <= 200; i++) run(i * 7919);
  assert.equal(run(42), run(42));
});
test('bilinmeyen durum adı sessizce yok sayılmaz', () => assert.throws(() => two({ conditions: ['sersem'] }), /GECERSIZ_SAVASCI/));
