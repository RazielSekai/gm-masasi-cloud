'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const F = require('./helpers/fixtures.js');
const SV = require('./helpers/schema-validator.js');
const ref = require('./helpers/a1615-reference.js');
const { E, mk, ev, clone, readJson, ORC, PLAYER_A, ROOM } = F;

// ---------------------------------------------------------------- doğrulayıcı öz-sınaması
const S = (schema) => SV.compile(Object.assign({ $schema: SV.DRAFT_2020_12 }, schema));
test('Şema doğrulayıcı öz-sınaması: kullanılan her anahtar sözcük için olumlu ve olumsuz vektörler', () => {
  const cases = [
    [{ type: 'integer' }, [1, 0, -5], [1.5, '1', null, true]], [{ type: ['string', 'null'] }, ['a', null], [1, {}]], [{ type: 'number' }, [1, 1.5], ['1']],
    [{ const: 'x' }, ['x'], ['y', null]], [{ enum: [1, 'a', null] }, [1, 'a', null], [2, 'b']],
    [{ type: 'object', required: ['a'], properties: { a: { type: 'integer' } } }, [{ a: 1 }, { a: 1, b: 2 }], [{}, { a: 'x' }]],
    [{ type: 'object', properties: { a: {} }, additionalProperties: false }, [{ a: 1 }, {}], [{ b: 1 }]],
    [{ type: 'object', additionalProperties: { type: 'integer' } }, [{ a: 1, b: 2 }], [{ a: 'x' }]],
    [{ type: 'array', items: { type: 'integer' }, minItems: 1, maxItems: 2 }, [[1], [1, 2]], [[], [1, 2, 3], ['a']]],
    [{ type: 'array', uniqueItems: true }, [[1, 2], [{ a: 1 }, { a: 2 }]], [[1, 1], [{ a: 1, b: 2 }, { b: 2, a: 1 }]]],
    [{ type: 'string', minLength: 2, maxLength: 3 }, ['ab', 'abc'], ['a', 'abcd']], [{ type: 'string', pattern: '^npc:[a-z]+$' }, ['npc:abc'], ['npc:', 'NPC:abc', 'xnpc:abc']],
    [{ type: 'integer', minimum: 1, maximum: 3 }, [1, 3], [0, 4]],
    [{ oneOf: [{ type: 'integer' }, { type: 'string' }] }, [1, 'a'], [null, 1.5]], [{ oneOf: [{ type: 'integer' }, { minimum: 0 }] }, [-1], [1]],
    [{ anyOf: [{ type: 'integer' }, { type: 'string' }] }, [1, 'a'], [null]], [{ allOf: [{ type: 'integer' }, { minimum: 2 }] }, [2], [1, 'a']], [{ not: { type: 'null' } }, [1], [null]],
    [{ if: { properties: { k: { const: 1 } }, required: ['k'] }, then: { required: ['v'] }, else: { required: ['w'] } }, [{ k: 1, v: 1 }, { k: 2, w: 1 }], [{ k: 1 }, { k: 2 }]],
    [{ $defs: { n: { type: 'integer' } }, type: 'object', properties: { a: { $ref: '#/$defs/n' } } }, [{ a: 1 }], [{ a: 'x' }]]
  ];
  for (const [schema, good, bad] of cases) { const v = S(schema); good.forEach(d => assert.equal(v(d).valid, true, JSON.stringify(schema) + ' ← ' + JSON.stringify(d))); bad.forEach(d => assert.equal(v(d).valid, false, JSON.stringify(schema) + ' ✗ ' + JSON.stringify(d))); }
  // bilinmeyen anahtar sözcük sessizce yok sayılmaz
  assert.throws(() => S({ type: 'object', patternProperties: { x: {} } }), /Desteklenmeyen anahtar sözcük/);
  assert.throws(() => S({ type: 'string', format: 'uuid' }), /Desteklenmeyen anahtar sözcük/);
  assert.throws(() => SV.compile({ $schema: 'http://json-schema.org/draft-07/schema#', type: 'string' }), /2020-12 değil/);
  assert.throws(() => S({ $ref: '#/$defs/yok' }), /çözülemedi/);
});

// ---------------------------------------------------------------- şema revizyonlarının sınırı: SESSİZ ANLAM DEĞİŞİMİ YOK
function diff(a, b, p, out) {
  if (JSON.stringify(a) === JSON.stringify(b)) return;
  if (a && b && typeof a === 'object' && typeof b === 'object' && !Array.isArray(a) && !Array.isArray(b)) {
    for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) { if (!(k in a)) out.push('+ ' + p + '/' + k); else if (!(k in b)) out.push('- ' + p + '/' + k); else diff(a[k], b[k], p + '/' + k, out); }
  } else out.push('~ ' + p);
}
test('Şema revizyonları (R1–R5) yalnızca belgelenen toplamsal/gevşetici farklardır; orijinal anlamlar korunur', () => {
  const c = []; diff(readJson('schemas/original/combatant.v1.schema.json'), readJson('schemas/combatant.v1.schema.json'), '#', c);
  const expectedC = ['~ #/title', '+ #/$defs/duration/properties/expiresAtRound'];
  for (const a of ['str', 'dex', 'con', 'int', 'wis', 'cha']) expectedC.push('~ #/$defs/abilityModifierMap/properties/' + a + '/maximum');
  expectedC.push('+ #/$defs/abilityModifierMap/description');
  assert.deepEqual(c.slice().sort(), expectedC.slice().sort());
  const e = []; diff(readJson('schemas/original/combatant-event.v1.schema.json'), readJson('schemas/combatant-event.v1.schema.json'), '#', e);
  const joined = e.join('\n');
  assert.match(joined, /~ #\/title/); assert.match(joined, /\+ #\/properties\/actionRunId/); assert.match(joined, /#\/properties\/eventType\/enum/);
  assert.ok(e.every(x => /^(~ #\/title|\+ #\/properties\/actionRunId|~ #\/properties\/eventType\/enum|~ #\/allOf)$/.test(x)), 'beklenmeyen şema farkı: ' + e.join(' | '));
  // olay türü listesi orijinalin üst kümesi; orijinal if/then kuralları aynen korunmuş
  const o = readJson('schemas/original/combatant-event.v1.schema.json'), r = readJson('schemas/combatant-event.v1.schema.json');
  assert.ok(o.properties.eventType.enum.every(t => r.properties.eventType.enum.includes(t)));
  assert.deepEqual(r.allOf.slice(0, o.allOf.length), o.allOf);
  assert.deepEqual(r.properties.eventType.enum.filter(t => !o.properties.eventType.enum.includes(t)).sort(), ['damage_and_condition', 'effect_applied']);
});

test('Geriye uyumluluk: ORİJİNAL şemaya göre geçerli her belge revize şemada da geçerli (kayıt + 3 örnek olay)', () => {
  const oc = SV.compile(readJson('schemas/original/combatant.v1.schema.json')), rc = SV.compile(readJson('schemas/combatant.v1.schema.json'));
  const oe = SV.compile(readJson('schemas/original/combatant-event.v1.schema.json')), re = SV.compile(readJson('schemas/combatant-event.v1.schema.json'));
  assert.equal(oc(ORC).valid, true); assert.equal(rc(ORC).valid, true);
  for (const x of readJson('examples/combatant-events.examples.json').examples) { assert.equal(oe(x).valid, true); assert.equal(re(x).valid, true); }
  // R5: eski şemanın reddettiği yüksek kurtarma bonusu yeni şemada geçerli (+16), +21 hâlâ geçersiz
  const hi = clone(ORC); hi.statBlock.savingThrowBonuses = { con: 16 };
  assert.equal(oc(hi).valid, false); assert.equal(rc(hi).valid, true); assert.equal(E.validateCombatant(hi).valid, true);
  hi.statBlock.savingThrowBonuses.con = 21; assert.equal(rc(hi).valid, false); assert.equal(E.validateCombatant(hi).valid, false);
});

// ---------------------------------------------------------------- şema ↔ motor doğrulayıcı diferansiyel fuzz
function mulberry32(a) { return function () { a |= 0; a = a + 0x6D2B79F5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; }
function paths(o, base = [], out = []) { if (o && typeof o === 'object') for (const k of Object.keys(o)) { out.push(base.concat(k)); paths(o[k], base.concat(k), out); } return out; }
const get = (o, p) => p.reduce((x, k) => x[k], o);
function mutate(doc, rnd) {
  const d = clone(doc), ps = paths(d), p = ps[Math.floor(rnd() * ps.length)], parent = get(d, p.slice(0, -1)), key = p[p.length - 1];
  const op = rnd();
  const junk = [null, 'x', '', -1, 0, 1, 31, 100000, true, false, [], {}, 1.5, 'a'.repeat(150), 'npc:ok-one', 'poisoned', 'turn_ended'];
  if (op < 0.25) { if (Array.isArray(parent)) parent.splice(key, 1); else delete parent[key]; }
  else if (op < 0.35 && parent && typeof parent === 'object' && !Array.isArray(parent)) parent['zzUnknown'] = 1;
  else parent[key] = junk[Math.floor(rnd() * junk.length)];
  return d;
}
function crossFieldViolation(d) {
  try {
    const h = d.statBlock.hitPoints; if (Number.isInteger(h.current) && Number.isInteger(h.maximum) && h.current > h.maximum) return true;
    if (Array.isArray(d.resources) && d.resources.some(r => Number.isInteger(r.current) && Number.isInteger(r.maximum) && r.current > r.maximum)) return true;
    for (const k of ['conditions', 'activeEffects']) { const ids = (d[k] || []).map(x => x && x.id); if (new Set(ids).size !== ids.length) return true; }
  } catch (e) { /* yapı bozuksa zaten çapraz kural değil */ }
  return false;
}
function richCombatant() {
  let c = mk({ resources: [{ id: 'r1', label: 'Çığlık', current: 1, maximum: 1, reset: 'long_rest' }], savingThrowBonuses: { wis: 2 } });
  const ctx = { combat: { active: true, round: 2, order: [{ actorId: PLAYER_A }, { actorId: c.actorId }], turnIndex: 0 } };
  c = E.applyEvent(c, ev('condition_add', { conditionId: 'frightened', duration: { kind: 'rounds', amount: 2, endEvent: 'turn_ended', endActorId: c.actorId }, saveToEnd: { ability: 'wis', dc: 12, timing: 'turn_end', repeat: true, endsOnSuccess: true } }, { eventId: 'rich-cond-0001', source: { actorId: PLAYER_A, name: 'Çığlık', itemInstanceId: 'i1', effectId: 'e1' } }), ctx).combatant;
  c = E.applyEvent(c, ev('effect_applied', { name: 'Taş Deri', duration: { kind: 'seconds', amount: 600 }, effect: { grants: { damageResistances: ['slashing'] } } }, { eventId: 'rich-eff-0001' }), ctx).combatant;
  assert.equal(E.validateCombatant(c).valid, true); return c;
}
test('Diferansiyel fuzz (5000 tohumlu mutasyon): şema doğrulayıcısı ile motor doğrulayıcısı aynı kararı verir (yalnızca belgelenen alanlar-arası kurallar hariç)', () => {
  const vc = SV.compile(readJson('schemas/combatant.v1.schema.json'));
  const rnd = mulberry32(0xA1616);
  const base = richCombatant(); assert.equal(vc(base).valid, true);
  let invalid = 0, valid = 0, crossOnly = 0;
  for (let i = 0; i < 5000; i++) {
    let d = mutate(base, rnd); if (rnd() < 0.3) d = mutate(d, rnd);
    const s = vc(d).valid, m = E.validateCombatant(d).valid;
    if (s === m) { s ? valid++ : invalid++; continue; }
    if (s && !m && crossFieldViolation(d)) { crossOnly++; continue; }
    assert.fail('şema=' + s + ' motor=' + m + ' belge=' + JSON.stringify(d) + '\n' + JSON.stringify(vc(d).errors.slice(0, 2)) + JSON.stringify(E.validateCombatant(d).errors.slice(0, 2)));
  }
  assert.ok(invalid > 1500 && valid > 100, 'fuzz dağılımı dengesiz: geçersiz=' + invalid + ' geçerli=' + valid);
  assert.ok(crossOnly >= 0);
});

test('Diferansiyel fuzz (4000 mutasyon): olay şeması ile motor olay doğrulayıcısı aynı kararı verir; tüm 14 olay türü kapsanır', () => {
  const ve = SV.compile(readJson('schemas/combatant-event.v1.schema.json'));
  const rnd = mulberry32(0xE16);
  const sv = { ability: 'wis', total: 14, dc: 13, success: true, conditionRecordId: 'cond:x:y' };
  const bases = [
    ev('damage', { amount: 5, damageType: 'fire', magical: true }), ev('healing', { amount: 3 }), ev('temporary_hp', { amount: 4 }),
    ev('condition_add', { conditionId: 'poisoned', duration: { kind: 'seconds', amount: 60 } }), ev('condition_remove', { conditionId: 'poisoned' }), ev('saving_throw_resolved', sv),
    ev('turn_started', { actorId: PLAYER_A }), ev('turn_ended', { actorId: PLAYER_A }), ev('round_started', {}), ev('time_advanced', { toGameTimeSeconds: 500 }),
    ev('effect_expired', { effectId: 'eff:a' }), ev('combat_ended', {}), ev('damage_and_condition', { amount: 4, damageType: 'poison', conditionId: 'poisoned', duration: { kind: 'manual' } }),
    ev('effect_applied', { name: 'Etki', duration: { kind: 'manual' }, effect: {} }), ev('damage', { amount: 1, damageType: 'fire' }, { actionRunId: 'run-1' })
  ];
  assert.deepEqual([...new Set(bases.map(b => b.eventType))].sort(), E.EVENT_TYPES.slice().sort());
  bases.forEach(b => { assert.equal(ve(b).valid, true, b.eventType); assert.equal(E.validateEvent(b).valid, true, b.eventType); });
  let invalid = 0;
  for (let i = 0; i < 4000; i++) {
    let d = mutate(bases[i % bases.length], rnd); if (rnd() < 0.2) d = mutate(d, rnd);
    const s = ve(d).valid, m = E.validateEvent(d).valid;
    if (!s) invalid++;
    assert.equal(m, s, 'şema=' + s + ' motor=' + m + ' olay=' + JSON.stringify(d) + '\n' + JSON.stringify(ve(d).errors.slice(0, 2)) + JSON.stringify(E.validateEvent(d).errors.slice(0, 2)));
  }
  assert.ok(invalid > 1500);
});

test('A16.15 alıntı bütünlüğü ve kaynak SHA-256 kaydı', () => {
  const r = ref.verifyExcerptIntegrity();
  assert.deepEqual(r.problems, []); assert.equal(r.excerptCount, 6); assert.match(r.sourceSha256, /^[0-9a-f]{64}$/);
  assert.equal(r.sourceSha256, '9f23a9848b608140a8f8f511e6f32a92866f2f07581299512bcce5c2ae69e764');
  assert.equal(readJson('fixtures/damage-parity-golden.v1.json').sourceHtmlSha256, r.sourceSha256);
});
