'use strict';
/*
 * GM Masası A16.16 — UÇTAN UCA DEMO (Node; bellek içi RPC referans modeli ile).
 * Çalıştırma: node examples/integration/demo-node.js
 *
 * Gösterdiği akış (A16.15 entegrasyonunun Node'daki karşılığı):
 *   1) GM, odaya bir savaşçı ekler (npc:orc-raider-01).
 *   2) Oyuncu, Zehirli Hançer eşyasını kullanır: A16.15'in resolveInventoryStructuredAction() sonucu
 *      (başarısız kurtarma → damage_and_condition) dış hedefe uygulanır.
 *   3) Aynı eylem ağ hatası sonrası YENİDEN gönderilir → tekrar uygulanmaz (idempotent).
 *   4) GM tur/round ilerletir → saat olayları; süre/kurtarma yönetilir.
 * Bu demo GERÇEK Supabase'e BAĞLANMAZ; RPC yerine tests/helpers/memory-room-backend.js kullanılır.
 */
const path = require('path');
const root = path.join(__dirname, '..', '..');
const Engine = require(path.join(root, 'src', 'combatant-engine.v1.js'));
const Adapter = require(path.join(root, 'src', 'combatant-a16-adapter.v1.js'));
const { createBackend } = require(path.join(root, 'tests', 'helpers', 'memory-room-backend.js'));
const ORC = require(path.join(root, 'examples', 'combatant.orc-raider-01.example.json'));

const OYUNCU_A = '11111111-1111-4111-8111-111111111111';
const backend = createBackend();
backend.addRoom({ code: '330776', inviteKey: 'davet-anahtari', gmKey: 'gm-anahtari', members: [OYUNCU_A] });
const oturum = { code: '330776', inviteKey: 'davet-anahtari', memberId: OYUNCU_A, gmKey: 'gm-anahtari' }; // host: GM anahtarı da var
const adapter = Adapter.createAdapter({ engine: Engine, rpc: backend.rpc, session: oturum });
const snapshot = (t, combat) => ({ room: { room_code: '330776', gm_memory: { game_time_seconds: t, combat } }, players: [{ id: OYUNCU_A, role: 'player', display_name: 'Aylin' }] });

(async () => {
  const log = (...a) => console.log(...a);
  log('1) GM savaşçı ekler:', (await adapter.upsertCombatant(ORC, null)).status);

  // A16.15'in resolveInventoryStructuredAction() sonucu (başarısız kurtarma) — alan adları A16.15 ile aynı
  const a1615Sonuc = { target: 'Ork Akıncı 1', targetScope: 'selected', success: false, outcome: { kind: 'damage_and_condition', amount: 8, damageType: 'poison', condition: 'Zehirlenmiş', durationSeconds: 0, targetScope: 'selected', targetName: 'Ork Akıncı 1', source: 'Zehirli Hançer', magical: true } };
  const cozum = { kind: 'save_damage_condition', duration: '1 tur' };
  const outcome = Adapter.buildOutcomeFromAction({ result: a1615Sonuc, resolution: cozum, itemName: 'Zehirli Hançer', sourceActorId: OYUNCU_A });
  const actionRunId = 'eylem-' + 'a1b2c3d4'; // GERÇEKTE: kullanıcı tıklamasında crypto.randomUUID() ile bir kez üretilir ve yeniden denemede AYNI kalır
  const bas = snapshot(420, { active: true, round: 2, order: [{ actorId: OYUNCU_A, actorName: 'Aylin', actorType: 'player', awareOfParty: true }, { actorId: ORC.actorId, actorName: 'Ork Akıncı 1', actorType: 'npc', awareOfParty: true, hostileToParty: true }], turnIndex: 0, currentActorId: OYUNCU_A, turnId: 'savas-t1' });

  const r1 = await adapter.routeOutcome({ targetRef: { kind: 'combatant', actorId: ORC.actorId }, outcome, actionRunId, snapshot: bas });
  log('2) Eşya sonucu uygulandı:', r1.status, '|', r1.notices.join(' '), '| Can:', r1.combatant.statBlock.hitPoints.current + '/' + r1.combatant.statBlock.hitPoints.maximum, '| revizyon:', r1.combatant.revision);

  const r2 = await adapter.routeOutcome({ targetRef: { kind: 'combatant', actorId: ORC.actorId }, outcome, actionRunId, snapshot: bas });
  log('3) Aynı eylem yeniden gönderildi:', r2.status, '|', r2.code, '| Can:', r2.combatant.statBlock.hitPoints.current);

  const sonra = snapshot(426, { ...bas.room.gm_memory.combat, round: 3, turnIndex: 1, currentActorId: ORC.actorId, turnId: 'savas-t2' });
  const ozet = await adapter.dispatchClockEvents({ previousSnapshot: bas, nextSnapshot: sonra });
  log('4) Saat olayları:', JSON.stringify({ planlanan: ozet.planned, uygulanan: ozet.applied, degisiklikYok: ozet.noChange, reddedilen: ozet.rejected.length, bekleyenKurtarma: ozet.pendingSaves.length }));
  const son = (await adapter.listCombatants()).combatants[0];
  log('   Son durum → koşullar:', son.conditions.map(c => c.displayName + ' [' + c.duration.kind + (c.duration.expiresAtRound !== undefined ? ', round≤' + c.duration.expiresAtRound : '') + ']').join(', ') || '(yok)');
  log('   RPC çağrıları:', [...new Set(backend.calls.map(c => c.name))].join(', '));
  log('TAMAM (demo): gerçek Supabase\'e hiçbir şey yazılmadı.');
})().catch(e => { console.error('DEMO HATASI:', e); process.exit(1); });
