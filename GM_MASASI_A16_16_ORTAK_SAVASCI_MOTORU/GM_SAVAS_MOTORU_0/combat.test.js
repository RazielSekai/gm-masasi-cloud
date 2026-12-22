const test = require('node:test'), assert = require('node:assert/strict');
const C = require('./combat-turn-engine.js');
const mk = (id, side, x, o) => Object.assign({ id, name: id, side, x, y: 0, hp: 20, maxHp: 20, ac: 13, speed: 30, abilities: { dex: side === 'party' ? 16 : 10, con: 14 }, attacks: [{ id: 'k', toHit: 5, dice: [1, 8], bonus: 3, type: 'slashing', range: 5 }] }, o);
const seq = a => () => a.shift();
const two = (p, e) => C.startCombat([mk('oyuncu', 'party', 0, p), mk('ork', 'enemy', 1, e)], seq([15, 5]));
const atk = id => ({ id, actorId: 'oyuncu', type: 'attack', targetId: 'ork', attackId: 'k' });
const me = { role: 'player', actorId: 'oyuncu' }, gm = { role: 'gm' };

test('yetki, sıra, menzil, tekrar', () => {
  const s = two();
  assert.equal(C.act(s, { id: '1', actorId: 'ork', type: 'end_turn' }, me).code, 'YETKISIZ');
  assert.equal(C.act(s, { id: '1', actorId: 'ork', type: 'end_turn' }, gm).code, 'SIRA_SENDE_DEGIL');
  assert.equal(C.act(two({}, { x: 3 }), atk('1'), me).code, 'MENZIL_DISI');
  const r = C.act(s, atk('a'), me, seq([10, 4]));
  assert.equal(r.state.actors.ork.hp, 13);
  assert.equal(C.act(r.state, atk('a'), me).code, 'TEKRAR');
  assert.equal(C.act(r.state, atk('b'), me).code, 'EYLEM_HARCANDI');
});
test('kritik zarları iki katlar; direnç yarıya indirir', () => {
  assert.equal(C.act(two(), atk('a'), me, seq([20, 4, 5])).state.actors.ork.hp, 8);
  assert.equal(C.act(two({}, { resist: ['slashing'] }), atk('a'), me, seq([10, 4])).state.actors.ork.hp, 17);
});
test('ölüm kurtarması zorunlu; 1 iki başarısızlık', () => {
  const s = two({ hp: 0 }, {}); s.actors.oyuncu.hp = 0;
  assert.equal(C.act(s, { id: 'e', actorId: 'oyuncu', type: 'end_turn' }, me).code, 'ONCE_OLUM_KURTARMASI');
  assert.equal(C.act(s, { id: 'd', actorId: 'oyuncu', type: 'death_save' }, me, seq([1])).state.actors.oyuncu.saves.f, 2);
});
test('konsantrasyon: DC bekler, başarısızsa bozulur', () => {
  const r = C.act(two({}, { concentrating: 'büyü' }), atk('a'), me, seq([10, 4]));
  assert.equal(r.state.pending.dc, 10);
  assert.equal(C.act(r.state, { id: 'c', actorId: 'ork', type: 'concentration_save' }, gm, seq([2])).state.actors.ork.concentrating, null);
});
test('çok turlu uçtan uca savaşlar biter (200 tohum, tekrar edilebilir)', () => {
  const run = seed => {
    const roll = n => { seed = (seed * 48271) % 2147483647; return 1 + seed % n; };
    let s = C.startCombat([mk('a', 'party', 0), mk('b', 'party', 1), mk('x', 'enemy', 9), mk('y', 'enemy', 10)], roll), n = 0;
    while (!s.winner && n < 600) {
      const cur = s.actors[s.order[s.i]];
      const a = !s.pending && cur.side === 'party' && cur.hp === 0 && !cur.dead && !cur.stable && !cur.saved ? { id: 'n' + n, actorId: cur.id, type: 'death_save' } : C.chooseNpcAction(s, 'n' + n);
      const r = C.act(s, a, gm, roll); assert.ok(r.ok, r.code); s = r.state; n++;
    }
    assert.ok(s.winner, 'bitmedi ' + seed + ' ' + s.round + ' ' + Object.values(s.actors).map(c => [c.id, c.hp, c.x, c.y, c.dead, c.stable, c.saves.s, c.saves.f]).join(' | ')); return JSON.stringify(s);
  };
  for (let i = 1; i <= 200; i++) run(i * 7919);
  assert.equal(run(42), run(42));
});
