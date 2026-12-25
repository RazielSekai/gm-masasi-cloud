'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const F = require('./helpers/fixtures.js');
const { E, Adapter, mk, ROOT, ROOM, PLAYER_A, PLAYER_B, makeWorld, snapshot, ORC } = F;

const TOOL = path.join(ROOT, 'tools', 'sql_static_review.py');
const MIG = path.join(ROOT, 'supabase', 'proposed', 'PROPOSED_NOT_DEPLOYABLE_20261221000000_room_combatants_v1.sql');
const ROLL = path.join(ROOT, 'supabase', 'proposed', 'PROPOSED_NOT_DEPLOYABLE_20261221000000_room_combatants_v1.rollback.sql');
const py = spawnSync('python3', ['--version'], { encoding: 'utf8' });
const HAS_PY = py.status === 0;
const SQL = fs.readFileSync(MIG, 'utf8').replace(/\r\n/g, '\n');
function run(sqlText, withRollback = true) {
  const f = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'sqlrev-')), 'm.sql'); fs.writeFileSync(f, sqlText);
  const r = spawnSync('python3', [TOOL, f, ...(withRollback ? [ROLL] : [])], { encoding: 'utf8' });
  return { code: r.status, out: r.stdout + r.stderr };
}

test('#48 [G] Mevcut yetkilendirme deseni korunur: RPC argüman adları A16.15 ile aynı; SQL statik incelemesi (yetki-önce, REVOKE/GRANT, RLS, search_path) geçer', { skip: HAS_PY ? false : 'python3 bulunamadı' }, async () => {
  const r = run(SQL);
  assert.equal(r.code, 0, r.out);
  assert.match(r.out, /GUARDED=True/); assert.match(r.out, /21 denetim, 0 başarısız/);
  // adapter'ın gerçekte gönderdiği argüman adları, A16.15'in (üye: p_room_code+p_invite_key+p_member_id, GM: p_room_code+p_gm_key) desenine uyar
  const w = makeWorld(); await w.gm().upsertCombatant(mk(), null);
  const m = w.member(PLAYER_B); await m.routeOutcome({ targetRef: { kind: 'combatant', actorId: ORC.actorId }, outcome: { kind: 'damage', amount: 1, damageType: 'fire', targetScope: 'selected', source: 'T' }, eventId: 'authz-evt-0001', snapshot: snapshot() });
  await w.gm().removeCombatant(ORC.actorId, 1);
  const keys = {}; for (const c of w.backend.calls) keys[c.name] = new Set([...(keys[c.name] || []), ...Object.keys(c.args)]);
  const set = (...a) => new Set(a);
  const sub = (a, b) => [...a].every(x => b.has(x));
  assert.ok(sub(keys.dnd_get_room_combatants_v1, set('p_room_code', 'p_invite_key', 'p_member_id')));
  assert.ok(sub(keys.dnd_upsert_room_combatant_v1, set('p_room_code', 'p_gm_key', 'p_combatant', 'p_expected_revision')));
  assert.ok(sub(keys.dnd_remove_room_combatant_v1, set('p_room_code', 'p_gm_key', 'p_actor_id', 'p_expected_revision')));
  assert.ok(sub(keys.dnd_apply_room_combatant_event_v1, set('p_room_code', 'p_invite_key', 'p_member_id', 'p_gm_key', 'p_event', 'p_expected_revision', 'p_next_combatant', 'p_result')));
  // GM RPC'leri davet anahtarı göndermez; üye RPC'leri GM anahtarı göndermez (apply: p_gm_key yalnızca GM-only olaylarda dolu)
  assert.ok(!keys.dnd_upsert_room_combatant_v1.has('p_invite_key') && !keys.dnd_remove_room_combatant_v1.has('p_invite_key'));
  const memberApply = w.backend.calls.filter(c => c.name === 'dnd_apply_room_combatant_event_v1' && c.args.p_event.eventType === 'damage');
  assert.ok(memberApply.length >= 1 && memberApply.every(c => c.args.p_gm_key === null));
  assert.equal(Object.values(Adapter.RPC).length, 4);
});

const mutations = [
  ['search_path sabitlemesi kaldırıldı', s => s.replace('set search_path = pg_catalog, public\nas $fn$', 'as $fn$'), /C7 /],
  ['PUBLIC\'e EXECUTE verildi', s => s.replace(/commit;\s*$/, "grant execute on function public.dnd_get_room_combatants_v1(text, text, uuid) to public;\ncommit;"), /C8 /],
  ['anon için tablo politikası eklendi', s => s.replace(/commit;\s*$/, "create policy p on public.dnd_room_combatants for select to anon using (true);\ncommit;"), /C11 /],
  ['RLS kapatıldı', s => s.replace('alter table public.dnd_room_combatants         enable row level security;', ''), /C11 /],
  ['tabloya doğrudan GRANT eklendi', s => s.replace(/commit;\s*$/, "grant select on table public.dnd_room_combatants to anon;\ncommit;"), /C11 /],
  ['yıkıcı komut eklendi', s => s.replace(/commit;\s*$/, "drop table public.dnd_rooms;\ncommit;"), /C13 /],
  ['dinamik SQL eklendi', s => s.replace("v_room := dnd_internal.room_id_for_member_v1(p_room_code, p_invite_key, p_member_id);\n  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;\n  return jsonb_build_object(\n    'room_code'", "execute 'select 1';\n  v_room := dnd_internal.room_id_for_member_v1(p_room_code, p_invite_key, p_member_id);\n  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;\n  return jsonb_build_object(\n    'room_code'"), /C9 /],
  ['yer tutucu fail-open yapıldı (return)', s => s.replace("raise exception 'dnd_combatant:contract_not_verified' using errcode = 'P0001';", 'return null;'), /C15 /],
  ['doğrulanmamış tabloya (dnd_rooms) başvuru', s => s.replace("  v_room := dnd_internal.room_id_for_member_v1(p_room_code, p_invite_key, p_member_id);\n  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;\n  return jsonb_build_object(\n    'room_code'", "  perform 1 from public.dnd_rooms;\n  v_room := dnd_internal.room_id_for_member_v1(p_room_code, p_invite_key, p_member_id);\n  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;\n  return jsonb_build_object(\n    'room_code'"), /C14 /],
  ['tabloya yetkiden ÖNCE erişim', s => s.replace("begin\n  v_room := dnd_internal.room_id_for_member_v1(p_room_code, p_invite_key, p_member_id);\n  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;\n  return jsonb_build_object(\n    'room_code'", "begin\n  perform 1 from public.dnd_room_combatants;\n  v_room := dnd_internal.room_id_for_member_v1(p_room_code, p_invite_key, p_member_id);\n  if v_room is null then raise exception 'dnd_combatant:unauthorized' using errcode = '42501'; end if;\n  return jsonb_build_object(\n    'room_code'"), /C10 /],
  ['revizyon karşılaştırması NULL-güvensiz yapıldı', s => s.split('revision is distinct from p_expected_revision').join('revision <> p_expected_revision'), /C16 /],
  ['parantez dengesi bozuldu', s => s.replace("not coalesce((p_rec->>'entityKind') = any (array['npc','monster','summon']), false)", "not coalesce((p_rec->>'entityKind') = any (array['npc','monster','summon']), false"), /C2 /],
  ['if/end if dengesi bozuldu', s => s.replace("    if not (v_key = any (v_top)) then return 'S2: tanimsiz ust duzey alan: ' || v_key; end if;", "    if not (v_key = any (v_top)) then return 'S2: tanimsiz ust duzey alan: ' || v_key;"), /C6 /],
  ['PUBLIC REVOKE\'u kaldırıldı', s => s.replace('revoke all on function public.dnd_get_room_combatants_v1(text, text, uuid)                                   from public;', ''), /C8 /],
  ['dahili fonksiyona anon GRANT verildi', s => s.replace(/commit;\s*$/, "grant execute on function dnd_internal.combatant_core_check_v1(jsonb) to anon;\ncommit;"), /C8 /],
  ['actorId CHECK kısıtı kaldırıldı', s => s.replace(/constraint dnd_room_combatants_actor_id_chk check \(actor_id ~ '\^npc:\[a-z0-9\]\[a-z0-9_-\]\{1,78\}\$'\),/, ''), /C12 /],
  ['fonksiyon adı mevcut nesneyle çakışacak biçimde (_v1 yok)', s => s.split('dnd_get_room_combatants_v1').join('dnd_get_snapshot'), /C5 |C8 |C4 /]
];
for (const [label, mutate, expect] of mutations) {
  test('SQL aracı mutasyon: ' + label + ' → araç KALMALI', { skip: HAS_PY ? false : 'python3 bulunamadı' }, () => {
    const mutated = mutate(SQL);
    assert.notEqual(mutated, SQL, 'mutasyon uygulanamadı (test metni SQL ile uyuşmuyor)');
    const r = run(mutated, false);
    assert.equal(r.code, 1, 'araç hatayı yakalamalıydı:\n' + r.out);
    assert.match(r.out, new RegExp('\\[KALDI\\] ' + expect.source), r.out);
  });
}

test('SQL aracı: GUARD kaldırılırsa dağıtılabilir durum açıkça raporlanır (GUARDED=False)', { skip: HAS_PY ? false : 'python3 bulunamadı' }, () => {
  const unguarded = SQL.replace(/do \$guard\$[\s\S]*?\$guard\$;/, '');
  const r = run(unguarded, false);
  assert.match(r.out, /GUARDED=False/); assert.match(r.out, /dağıtılabilir durumda/);
});

test('Migration dosyası: PROPOSED / NOT DEPLOYABLE başlığı ve [DOĞRULA-n] işaretleri mevcut; supabase/migrations/ altında DEĞİL', () => {
  assert.match(SQL, /PROPOSED \/ NOT DEPLOYABLE UNTIL DB CONTRACT VERIFIED/);
  for (let i = 1; i <= 5; i++) assert.match(SQL, new RegExp('\\[DOĞRULA-' + i + '\\]'));
  assert.equal(fs.existsSync(path.join(ROOT, 'supabase', 'migrations')), false, 'doğrulanmamış SQL supabase/migrations altına konmamalı (supabase db push onu seçerdi)');
  assert.match(path.basename(MIG), /^PROPOSED_NOT_DEPLOYABLE_/);
});

test('Model ↔ SQL eşliği: tekrar-koruma anahtarı türetmesi motor, sunucu modeli ve SQL metninde aynı kuralı izler', () => {
  const { dedupeKeys } = require('./helpers/memory-room-backend.js');
  const { ev } = F;
  const cases = [
    ['damage', { amount: 1, damageType: ' FIRE ' }], ['condition_add', { conditionId: ' Zehirlenmiş ', duration: { kind: 'manual' } }], ['damage_and_condition', { amount: 1, damageType: 'Poison', conditionId: 'poisoned', duration: { kind: 'manual' } }],
    ['condition_remove', { conditionId: 'Korkmuş' }], ['healing', { amount: 2 }], ['temporary_hp', { amount: 2 }], ['effect_applied', { name: ' Taş Deri ', duration: { kind: 'manual' } }], ['turn_ended', { actorId: 'x' }]
  ];
  for (const [type, payload] of cases) { const e = ev(type, payload, { actionRunId: 'run-parity-0001' }); assert.deepEqual(E.dedupeKeysForEvent(e), dedupeKeys(e), type); }
  assert.deepEqual(E.dedupeKeysForEvent(ev('damage', { amount: 1, damageType: 'fire' })), []);
  for (const frag of ["lower(btrim(coalesce(v_pl->>'damageType', '')))", "lower(btrim(coalesce(v_pl->>'conditionId', '')))", "lower(btrim(coalesce(v_pl->>'name', '')))", "v_base || 'condition_add|'", "v_base || 'effect_applied|'"]) assert.ok(SQL.includes(frag), 'SQL türetmesi eksik: ' + frag);
});
