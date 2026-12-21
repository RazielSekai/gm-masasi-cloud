# A16.15 ↔ Ortak Savaşçı Motoru — Entegrasyon Rehberi ve API Başvurusu

Bu belge Ana Geliştirici Kamil'in A16.16 sürümünde modülleri A16.15'e bağlaması içindir.
**A16.15 HTML bu pakette DEĞİŞTİRİLMEDİ.** Aşağıdaki kod parçacıkları *örnektir*; A16.15'e uygulanmamış ve tarayıcıda çalıştırılmamıştır (çalışan karşılığı Node'daki `examples/integration/demo-node.js` demosudur).

> **Ön koşul:** Önerilen SQL (`supabase/proposed/…`) DB sözleşmesi doğrulanıp dağıtılmadan adapter gerçek Supabase'e karşı ÇALIŞMAZ (RPC'ler yok). Önce `docs/DB_SOZLESMESI_DOGRULAMA_LISTESI.md` tamamlanmalıdır.

## 1. Dosyalar ve yükleme

| Dosya | Rol |
|-------|-----|
| `src/combatant-engine.v1.js` | Saf mekanik çekirdek. Tarayıcıda `window.GMCombatantEngineV1`, Node'da `require()`. Ağ/DOM/Supabase/saat/rastgelelik **yok**. |
| `src/combatant-a16-adapter.v1.js` | A16.15 köprüsü. `window.GMCombatantA16AdapterV1`. RPC fonksiyonu **enjekte edilir**. |

Tek HTML dosyasında iki betik, ana betikten **önce** eklenir (adapter, motoru `window.GMCombatantEngineV1` üzerinden bulur):

```html
<script>/* combatant-engine.v1.js içeriği */</script>
<script>/* combatant-a16-adapter.v1.js içeriği */</script>
```

## 2. Adapter'ı kurma (A16.15 oturum alanlarıyla)

A16.15 `session` nesnesi `code`, `inviteKey`, `memberId`, `gmKey` alanlarını kullanır; `rpc(name, args, options)` yardımcısı hata durumunda `Error` fırlatır. Adapter ikisini de olduğu gibi kullanır:

```js
const combatants = GMCombatantA16AdapterV1.createAdapter({
  rpc: (name, args, options) => rpc(name, args, options),   // A16.15'in mevcut rpc yardımcısı
  session: () => session,                                   // {code, inviteKey, memberId, gmKey?}
  maxRetries: 3                                             // stale_revision için güvenli yeniden deneme
});
```

Adapter **yalnızca** şu dört RPC'yi çağırır: `dnd_get_room_combatants_v1`, `dnd_upsert_room_combatant_v1`, `dnd_remove_room_combatant_v1`, `dnd_apply_room_combatant_event_v1`. `gm_memory.combat`'e ve oyuncu karakterine **yazmaz**.

## 3. Eşya sonucunu dış hedefe uygulama

A16.15'te GM bir hedef seçer; hedefin kalıcı kimliği `targetRef` ile verilir (**ad kimlik değildir**):

```js
// Oyuncu:  { kind: 'player',     playerId: '<odadaki gerçek oyuncu UUID>' }
// NPC:     { kind: 'combatant',  actorId:  'npc:orc-raider-01' }

// Tıklama anında BİR KEZ üretilir; ağ hatasında yeniden gönderirken AYNI kalmalı (idempotency anahtarı):
const actionRunId = 'run-' + crypto.randomUUID();

const result = resolveInventoryStructuredAction(/* mevcut A16.15 çağrısı */);        // başarı/başarısızlığı ZATEN belirler
const outcome = GMCombatantA16AdapterV1.buildOutcomeFromAction({
  result, resolution, itemName, sourceActorId: session.memberId
});
const r = await combatants.routeOutcome({ targetRef, outcome, actionRunId, snapshot: lastSnapshot });

if (r.route === 'player') { /* mevcut A16.15 akışı: inventoryApplyResolvedOutcome + persistCharacterRecord */ }
else if (r.ok) { showNotices(r.notices); r.emittedEvents; r.pendingSaves; }
else showError(r.code, r.message);
```

Önemli noktalar:

* `routeOutcome`, oyuncu hedefinde **hiçbir RPC çağırmaz** ve `{route:'player', applied:false}` döndürür; oyuncu yolu A16.15'te kalır.
* `eventId` verilmezse `actionRunId` + hedef + sonuç türünden **kararlı** biçimde türetilir. İkisi de yoksa istek reddedilir (`EVENT_ID_REQUIRED`); `Date.now()` ile kimlik üretilmez.
* `buildOutcomeFromAction`, A16.15'in `inventoryDurationSeconds` fonksiyonunun **"1 tur", "1 gün"** gibi süreleri 0 saniye saymasına karşı süre metnini (`resolution.duration`) kendisi ayrıştırır (tur→round, dakika/saat/gün→saniye). Dış hedefte A16.15'in outcome üretmediği `apply_effect` için outcome'u kendisi üretir.
* A16.15'in eski etki anahtarları (`resistances`, `immunities`, `vulnerabilities`, `allDamageResistance`, `conditionsAdd`, `conditionsOnExpire`) motorun `effect.grants` biçimine çevrilir (`legacyEffectsToGrants`).

## 4. Saat ve tur olayları (süre/koşul sona ermesi)

Süre **cihaz saatine bakmaz**; `gm_memory.game_time_seconds`, `memory.combat.round` ve `turnId` değişimlerinden doğar. GM anahtarı olan istemci (host), snapshot'ı her yenilediğinde önceki/yeni snapshot'ı verir:

```js
// A16.15'in mevcut saat/tur işleme noktasında (yalnızca host/GM istemcisi):
const s = await combatants.dispatchClockEvents({ previousSnapshot, nextSnapshot });
// s = { planned, applied, noChange, alreadyApplied, rejected[], pendingSaves[], notices[], emittedEvents[] }
for (const p of s.pendingSaves) askGmToRoll(p.targetActorId, p.ability, p.dc, p.bonus);   // zar motorda YOK
```

* Olay kimlikleri snapshot farkından **deterministik** üretilir; birden çok istemci aynı farkı işlese bile sunucu ledger'ı tekrarı engeller.
* Kurtarmayla biten durumlar için motor yalnızca "bekleyen kurtarma" bildirir. GM zarı mevcut `dnd_roll_dice` akışıyla atar, sonucu `combatants.applyEvent({actorId, event: <saving_throw_resolved>})` ile gönderir (GM anahtarı gerekir).
* **Bilinen sınır:** `previousSnapshot` host tarayıcısı yenilenince kaybolur; kaçırılan `turn_*`/`round_*` olayları sonradan üretilmez. Oyun-saati tabanlı süreler yine de bir sonraki olayda "tembel süpürme" ile düzelir. Öneri: host istemcisi son işlenen snapshot'ı `sessionStorage`'da saklasın (bkz. devir raporu §10).

## 5. GM paneli: savaşçı yönetimi ve savaş sırasıyla eşleme

```js
// 1) Kayıt oluşturma — stat UYDURULMAZ; disposition ve awareOfParty AÇIKÇA verilmeli
const r = GMCombatantEngineV1.createCombatantRecord({ actorId:'npc:goblin-scout-01', name:'Goblin Gözcü', entityKind:'monster',
  disposition:'hostile', awareOfParty:true, lifecycle:{ zeroHpPolicy:'dead' },
  statBlock:{ armorClass:13, hitPoints:{ maximum:7 }, abilityScores:{ str:8, dex:14, con:10, int:10, wis:8, cha:8 } } });
if (r.ok) await combatants.upsertCombatant(r.combatant, null);       // yeni: expectedRevision=null; güncelleme: mevcut revizyon

// 2) Savaş sırası önerisi — initiative KOPYALANMAZ; sırayı yalnızca gm_memory.combat sahiplenir
const entry = GMCombatantA16AdapterV1.proposeOrderEntry(record);       // {actorId, actorName, actorType:'npc', awareOfParty, hostileToParty}
const chk   = GMCombatantA16AdapterV1.checkCombatStartRules(orderEntries);   // A16.15 savaş başlatma kurallarının salt-okunur ön kontrolü
const link  = GMCombatantA16AdapterV1.linkCombatOrder(GMCombatantA16AdapterV1.readClockContext(snapshot).combat, list);  // linked / unlinkedNpcEntries / combatantsNotInOrder / mismatches
```

* `hostileToParty` **yalnızca** açık `disposition === 'hostile'` değerinden gelir; isimden/ırktan çıkarılmaz.
* Savaşçı eklemek savaşı başlatmaz. Savaşı başlatan tek yol, mevcut GM akışının `memory.combat`'ı güncellemesidir.
* Sırada olup savaşçı kaydı olmayan NPC yalnızca raporlanır (`unlinkedNpcEntries`); otomatik kayıt açılmaz.

## 6. Motor API'si (saf; ağ yok)

| İşlev | Açıklama |
|-------|----------|
| `applyOutcomeToCombatant(combatant, outcome, context)` | A16.15 eşya sonucunu uygular → `{ok,status,combatant,changed,notices,emittedEvents,pendingSaves,blocked,assumptions,details,ledgerEntry,event,code,message}` |
| `applyEvent(combatant, event, context)` | Şema biçimli olayı uygular (14 olay türü) |
| `buildEventFromOutcome(combatant, outcome, context)` | Sonuç → şema olayı |
| `resolveIncomingDamage(combatant, events, now)` | A16.15 `resolveIncomingDamageEvents` ile aynı algoritma (savaşçı savunmaları) |
| `resolveIncomingDamageWithDefense(defense, events)` | Aynı algoritma, A16.15 savunma nesnesiyle |
| `validateCombatant(rec)` / `validateEvent(ev)` | Yapısal (şema ile diferansiyel testli) + alanlar-arası kurallar |
| `createCombatantRecord(input)` | Stat uydurmayan kurucu |
| `getSavingThrowBonus(c, ability)` | Açık bonus; yoksa **yalnızca** yetenek değiştiricisi + uyarı |
| `effectiveDefenses(c, now)` | Kalıcı savunma + süresi dolmamış etkilerin `grants` değerleri |
| `parseDurationText`, `buildDurationFromOutcome`, `completeDuration` | Süre modeli |
| `createMemoryLedger`, `makeEventId`, `dedupeKeysForEvent` | Idempotency yardımcıları |
| `resolveConditionName`, `resolveDamageType`, `normalizeText`, `abilityModifier`, `isActorId` | Yardımcılar |

`context`: `{ eventId (zorunlu), gameTimeSeconds, round, turnId, roomCode, combat:{active,round,order[],turnIndex}, source:{actorId,name,itemInstanceId,effectId}, actionRunId?, ledger? }`.

**Durumlar:** `applied` · `no_change` · `already_applied` · `rejected`. Reddedilen sonuçta kayıt **değişmez** ve `ledgerEntry` `null`'dır.

**Hata kodları (motor):** `EVENT_ID_REQUIRED`, `EVENT_INVALID`, `COMBATANT_INVALID`, `COMBATANT_REQUIRED`, `TARGET_MISMATCH`, `TARGET_REMOVED`, `ALREADY_APPLIED`, `ALREADY_APPLIED_ACTION`, `DURATION_INVALID`, `LIMIT_EXCEEDED`, `SAVE_RULE_INVALID`, `SAVE_MISMATCH`, `SAVE_INCONSISTENT`, `RECORD_NOT_FOUND`, `RESULT_INVALID`, `UNSUPPORTED_EVENT`, `OUTCOME_INVALID`, `OUTCOME_UNSUPPORTED`, `SCOPE_INVALID`.

**Üretilen bildirim olayları (`emittedEvents`):** `damage_taken` (yalnızca gerçek Can kaybında), `temporary_hp_absorbed`, `zero_hp_reached` (`needsGmDecision` politikası `manual` iken), `lifecycle_changed`, `combatant_died`, `condition_added`, `condition_removed`, `effect_applied`, `effect_expired`.

## 7. Adapter API'si

`createAdapter({engine?, rpc, session, maxRetries})` → `listCombatants()`, `resolveTarget(targetRef, snapshot)`, `routeOutcome(args)`, `applyEvent({actorId,event,combat?})`, `dispatchClockEvents({previousSnapshot,nextSnapshot})`, `upsertCombatant(record, expectedRevision)`, `removeCombatant(actorId, expectedRevision)`.
Saf yardımcılar: `resolveTargetRef`, `readClockContext`, `normalizeCombatLite`, `proposeOrderEntry`, `linkCombatOrder`, `checkCombatStartRules`, `buildOutcomeFromAction`, `legacyEffectsToGrants`, `buildClockEventPlan`, `hash64`.

**Adapter hata kodları:** `SESSION_INCOMPLETE`, `GM_KEY_REQUIRED`, `ROOM_MISMATCH`, `RESPONSE_INVALID`, `COMBATANT_INVALID`, `DUPLICATE_ACTOR_ID`, `RPC_FAILED` (fırlatılır), `TARGET_REF_INVALID`, `TARGET_NAME_NOT_IDENTITY`, `TARGET_NOT_FOUND`, `TARGET_DUPLICATE_ID`, `EVENT_ID_REQUIRED`, `STALE_REVISION_EXHAUSTED`; sunucu kodları büyük harfle iletilir (`STATIC_FIELDS_CHANGED`, `DELTA_INCONSISTENT`, `EVENT_NOT_ALLOWED`, `SOURCE_MISMATCH`, `ACTOR_EXISTS`, `NOT_FOUND`, `INVALID_COMBATANT`, …).

## 8. Eşzamanlılık ve yeniden deneme semantiği

1. Adapter güncel kaydı okur → motorla yerelde hesaplar → `p_expected_revision` ile gönderir.
2. Sunucu `stale_revision` derse adapter **aynı eventId ile** yeniden yükler/hesaplar (güvenli: idempotent). `maxRetries` tükenirse `STALE_REVISION_EXHAUSTED` — sessiz üzerine yazma yoktur.
3. Yerel hesap reddedilirse ve olay geçerliyse adapter, sunucuya **yazmayan bir probe** (`p_next_combatant: null`) gönderir; olay daha önce uygulanmışsa (ör. ağ hatası sonrası yeniden deneme) önceki sonuç döner. Bu davranış demo sırasında yakalanan bir hatanın düzeltmesidir (`tests/15_regression_replay.test.js`).
4. Revizyon yalnızca **kayıt içeriği değiştiğinde** artar; `no_change` olaylar da ledger'a yazılır (tekrar korunur).

## 9. Yapılmaması gerekenler

* `gm_memory.combat`'ı savaşçı adaptörü üzerinden yazmak, `round/turnIndex/currentActorId/turnId/initiative` alanlarını savaşçı kaydına koymak (şema, motor ve sunucu çekirdeği reddeder).
* Oyuncu karakterini `dnd_room_combatants`'a kopyalamak (`actorId` yalnızca `npc:<slug>`).
* Hedefi ad ile çözmek (`TARGET_NAME_NOT_IDENTITY`).
* `eventId`'yi `Date.now()`/rastgele ile her denemede yeniden üretmek (idempotency'yi bozar).
