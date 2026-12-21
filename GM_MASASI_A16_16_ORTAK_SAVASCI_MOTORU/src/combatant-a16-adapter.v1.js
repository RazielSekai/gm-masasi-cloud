/*!
 * GM Masası A16.16 — A16.15 ADAPTÖRÜ (v1)
 *
 * Görev: A16.15'teki oturum (session), snapshot, gm_memory.combat ve eşya sonucu (outcome)
 * sözleşmeleriyle Ortak Savaşçı Motoru arasında köprü kurmak.
 *
 *  - rpc fonksiyonu DEPENDENCY INJECTION ile verilir (A16.15'in rpc(name,args,options) yardımcısı
 *    veya testlerde stub). Bu dosya Supabase'i, DOM'u veya window.prompt'u KULLANMAZ.
 *  - gm_memory.combat'ı ASLA yazmaz; savaş başlatmaz; initiative/turn sahiplenmez. Yalnızca okur.
 *  - Oyuncu karakterini ASLA yazmaz (dnd_save_character_v3 akışı A16.15'te kalır).
 *  - Yalnızca şu 4 RPC'yi çağırır (isimler DB sözleşmesi doğrulanana dek ÖNERİDİR):
 *      dnd_get_room_combatants_v1, dnd_upsert_room_combatant_v1,
 *      dnd_remove_room_combatant_v1, dnd_apply_room_combatant_event_v1
 *  - Tarayıcıda window.GMCombatantA16AdapterV1, Node'da require() ile erişilir (UMD).
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory(function () { return require('./combatant-engine.v1.js'); });
  else root.GMCombatantA16AdapterV1 = factory(function () { return root.GMCombatantEngineV1; });
})(typeof globalThis !== 'undefined' ? globalThis : (typeof self !== 'undefined' ? self : this), function (getDefaultEngine) {
  'use strict';

  var RPC = Object.freeze({ GET: 'dnd_get_room_combatants_v1', UPSERT: 'dnd_upsert_room_combatant_v1', REMOVE: 'dnd_remove_room_combatant_v1', APPLY: 'dnd_apply_room_combatant_event_v1' });
  // Üyelerin gönderebildiği olaylar (eşya/büyü sonuçları). Diğerleri yalnızca GM anahtarıyla gönderilir.
  var MEMBER_EVENT_TYPES = ['damage', 'damage_and_condition', 'healing', 'temporary_hp', 'condition_add', 'condition_remove', 'effect_applied'];
  var GM_ONLY_EVENT_TYPES = ['saving_throw_resolved', 'turn_started', 'turn_ended', 'round_started', 'time_advanced', 'effect_expired', 'combat_ended'];
  var MAX_ORDER = 24;

  function AdapterError(code, message, details) {
    var e = new Error(message); e.name = 'AdapterError'; e.code = code; e.details = details || null; return e;
  }
  function isObj(x) { return x !== null && typeof x === 'object' && !Array.isArray(x); }
  function clone(x) { return x === undefined ? undefined : JSON.parse(JSON.stringify(x)); }
  function str(x) { return typeof x === 'string' ? x : (x === null || x === undefined ? '' : String(x)); }

  // Deterministik kısa özet (Date.now/Math.random yok). İki bağımsız FNV-1a → 16 hex.
  function hash64(s) {
    var h1 = 0x811c9dc5, h2 = 0x01000193 ^ 0x9e3779b9;
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      h1 ^= c; h1 = Math.imul(h1, 0x01000193) >>> 0;
      h2 ^= c + i; h2 = Math.imul(h2, 0x85ebca6b) >>> 0; h2 ^= h2 >>> 13;
    }
    return ('00000000' + (h1 >>> 0).toString(16)).slice(-8) + ('00000000' + (h2 >>> 0).toString(16)).slice(-8);
  }

  // ------------------------------------------------------------ A16.15 okuyucuları (yalnızca okuma, normalizeGmMemory/normalizeCombatState ile uyumlu)
  function normalizeCombatLite(raw) {
    var empty = { active: false, round: 0, order: [], turnIndex: 0, currentActorId: '', currentActorName: '', turnId: '' };
    if (!isObj(raw) || raw.active !== true) return empty;
    var order = (Array.isArray(raw.order) ? raw.order : []).filter(isObj).slice(0, MAX_ORDER).map(function (x) {
      var actorType = x.actorType === 'player' ? 'player' : 'npc';
      return { actorId: str(x.actorId), actorName: str(x.actorName).slice(0, 80), actorType: actorType, awareOfParty: actorType === 'player' || x.awareOfParty === true, hostileToParty: actorType === 'npc' && x.hostileToParty === true, initiativeTotal: Number.isInteger(Number(x.initiativeTotal)) ? Number(x.initiativeTotal) : null };
    }).filter(function (x) { return x.actorId && x.actorName; });
    var idx = Math.min(Math.max(0, order.length - 1), Math.max(0, Math.floor(Number(raw.turnIndex) || 0)));
    var actor = order[idx] || {};
    return { active: true, round: Math.max(1, Math.floor(Number(raw.round) || 1)), order: order, turnIndex: idx, currentActorId: str(raw.currentActorId || actor.actorId || ''), currentActorName: str(raw.currentActorName || actor.actorName || ''), turnId: str(raw.turnId || '') };
  }
  function normalizeGmMemoryLite(raw) {
    var v = raw;
    if (typeof v === 'string') { try { v = JSON.parse(v); } catch (e) { v = null; } }
    if (!isObj(v)) v = {};
    var combat = normalizeCombatLite(v.combat);
    return { game_time_seconds: Math.max(0, Math.floor(Number(v.game_time_seconds) || 0)), combat: combat };
  }
  // snapshot → saat/savaş bağlamı. Cihaz saati KULLANILMAZ.
  function readClockContext(snapshot) {
    var room = snapshot && snapshot.room ? snapshot.room : {};
    var mem = normalizeGmMemoryLite(room.gm_memory);
    return { roomCode: str(room.room_code), gameTimeSeconds: mem.game_time_seconds, combat: mem.combat, round: mem.combat.active ? mem.combat.round : 0, turnId: mem.combat.active ? mem.combat.turnId : '', currentActorId: mem.combat.active ? mem.combat.currentActorId : '' };
  }

  // ------------------------------------------------------------ hedef çözümleme
  // targetRef: {kind:'player', playerId} | {kind:'combatant', actorId}. Ad ile çözümleme YOKTUR.
  function resolveTargetRef(targetRef, ctx) {
    var snapshot = ctx && ctx.snapshot, combatants = (ctx && ctx.combatants) || [];
    function bad(code, message) { return { ok: false, code: code, message: message }; }
    if (!isObj(targetRef)) return bad('TARGET_REF_INVALID', 'targetRef nesne olmalı.');
    var keys = Object.keys(targetRef).filter(function (k) { return k !== 'kind'; });
    var allowed = targetRef.kind === 'player' ? ['playerId'] : targetRef.kind === 'combatant' ? ['actorId'] : [];
    if (!allowed.length) return bad('TARGET_REF_INVALID', 'targetRef.kind "player" veya "combatant" olmalı.');
    var extra = keys.filter(function (k) { return allowed.indexOf(k) < 0; });
    if (extra.length) return bad(extra.indexOf('targetName') >= 0 ? 'TARGET_NAME_NOT_IDENTITY' : 'TARGET_REF_INVALID', 'Hedef adı/serbest metin kalıcı kimlik değildir; izin verilmeyen alanlar: ' + extra.join(', '));
    if (targetRef.kind === 'player') {
      var pid = targetRef.playerId;
      if (typeof pid !== 'string' || !pid.trim() || pid.length > 100) return bad('TARGET_REF_INVALID', 'playerId odadaki gerçek oyuncu UUID\'si olmalı.');
      var players = ((snapshot && snapshot.players) || []).filter(function (p) { return p && p.role === 'player' && String(p.id) === pid; });
      if (!players.length) return bad('TARGET_NOT_FOUND', 'Bu odada ' + pid + ' kimlikli oyuncu bulunamadı.');
      if (players.length > 1) return bad('TARGET_DUPLICATE_ID', 'Odada yinelenen oyuncu kimliği: ' + pid);
      return { ok: true, kind: 'player', playerId: pid, player: players[0] };
    }
    var aid = targetRef.actorId;
    var eng = (ctx && ctx.engine) || getDefaultEngine();
    if (!eng.isActorId(aid)) return bad('TARGET_REF_INVALID', 'actorId npc:<slug> biçiminde olmalı.');
    var found = combatants.filter(function (c) { return c && c.actorId === aid; });
    if (!found.length) return bad('TARGET_NOT_FOUND', 'Bu odada ' + aid + ' kimlikli savaşçı bulunamadı.');
    if (found.length > 1) return bad('TARGET_DUPLICATE_ID', 'Odada yinelenen savaşçı kimliği: ' + aid);
    return { ok: true, kind: 'combatant', actorId: aid, combatant: found[0] };
  }

  // ------------------------------------------------------------ savaş sırası eşleme (yalnızca OKUMA)
  // Savaşa girişim sırası gm_memory.combat'tadır; burada kopyalanmaz.
  function proposeOrderEntry(combatant) {
    // initiative alanları kasıtlen YOK: zarlar GM/A16.15 akışında atılır. hostile yalnızca açık disposition'dan gelir.
    return { actorId: combatant.actorId, actorName: str(combatant.name).slice(0, 80), actorType: 'npc', awareOfParty: combatant.awareOfParty === true, hostileToParty: combatant.disposition === 'hostile' };
  }
  function linkCombatOrder(combat, combatants) {
    var byId = new Map(); (combatants || []).forEach(function (c) { byId.set(c.actorId, c); });
    var out = { linked: [], unlinkedNpcEntries: [], combatantsNotInOrder: [], mismatches: [], overLimit: false };
    if (!combat || !combat.active) { out.combatantsNotInOrder = (combatants || []).map(function (c) { return c.actorId; }); return out; }
    out.overLimit = combat.order.length > MAX_ORDER;
    var seen = new Set();
    combat.order.forEach(function (e) {
      if (e.actorType !== 'npc') return;
      var c = byId.get(e.actorId);
      if (!c) { out.unlinkedNpcEntries.push(e.actorId); return; }
      seen.add(e.actorId); out.linked.push({ actorId: e.actorId, entry: e, combatant: c });
      if (e.hostileToParty !== (c.disposition === 'hostile')) out.mismatches.push({ actorId: e.actorId, field: 'hostileToParty', order: e.hostileToParty, combatant: c.disposition === 'hostile' });
      if (e.awareOfParty !== (c.awareOfParty === true)) out.mismatches.push({ actorId: e.actorId, field: 'awareOfParty', order: e.awareOfParty, combatant: c.awareOfParty === true });
    });
    (combatants || []).forEach(function (c) { if (!seen.has(c.actorId)) out.combatantsNotInOrder.push(c.actorId); });
    return out;
  }
  // A16.15 validateGMCombatState kurallarının salt-okunur ön kontrolü (savaş başlatmaz).
  function checkCombatStartRules(order) {
    var errors = [];
    if (!Array.isArray(order) || order.length < 2 || order.length > MAX_ORDER) errors.push('Savaş girişim sırası 2–' + MAX_ORDER + ' aktörden oluşmalı.');
    var seen = new Set();
    (Array.isArray(order) ? order : []).forEach(function (x) {
      if (!x || !x.actorId) { errors.push('actorId eksik.'); return; }
      if (seen.has(x.actorId)) errors.push('Tekrarlanan aktör: ' + x.actorId); seen.add(x.actorId);
      if (x.actorType === 'npc' && String(x.actorId).indexOf('npc:') !== 0) errors.push('NPC kimliği npc:slug biçiminde olmalı: ' + x.actorId);
      if (x.actorType === 'npc' && x.awareOfParty !== true) errors.push(x.actorId + ' partinin varlığından haberdar değil; savaş sırasına eklenemez.');
    });
    if (!(Array.isArray(order) ? order : []).some(function (x) { return x && x.actorType === 'npc' && x.awareOfParty === true && x.hostileToParty === true; })) errors.push('Savaş başlatılamaz: partinin varlığından haberdar ve düşmanca davranan en az bir NPC gerekli.');
    return { ok: errors.length === 0, errors: errors };
  }

  // ------------------------------------------------------------ A16.15 eşya sonucu köprüsü
  // A16.15 etki anahtarları (resistances/immunities/vulnerabilities/allDamageResistance/conditionsAdd/conditionsOnExpire) → motor "grants".
  function legacyEffectsToGrants(effects) {
    var e = isObj(effects) ? clone(effects) : {};
    var grants = {};
    function arr(a) { return Array.isArray(a) ? a.slice() : null; }
    var r = arr(e.resistances) || arr(e.damageResistances), i = arr(e.immunities) || arr(e.damageImmunities), v = arr(e.vulnerabilities) || arr(e.damageVulnerabilities), ci = arr(e.conditionImmunities);
    if (r) grants.damageResistances = r; if (i) grants.damageImmunities = i; if (v) grants.damageVulnerabilities = v; if (ci) grants.conditionImmunities = ci;
    if (e.allDamageResistance === true) grants.allDamageResistance = true;
    var out = {};
    Object.keys(e).forEach(function (k) { if (['resistances', 'immunities', 'vulnerabilities', 'damageResistances', 'damageImmunities', 'damageVulnerabilities', 'conditionImmunities', 'allDamageResistance'].indexOf(k) < 0) out[k] = e[k]; });
    if (Object.keys(grants).length) out.grants = grants;
    return out;
  }
  // resolveInventoryStructuredAction() sonucu + çözümleme tanımı → motor sonucu (dış hedef için).
  function buildOutcomeFromAction(args) {
    var result = args && args.result, resolution = (args && args.resolution) || {}, itemName = str(args && args.itemName), sourceActorId = args && args.sourceActorId;
    if (!isObj(result) || result.cancelled) return null;
    if (result.targetScope === 'self') return null; // oyuncu kendi yolundan işler
    var outcome = isObj(result.outcome) ? clone(result.outcome) : null;
    if (!outcome && resolution.kind === 'apply_effect') {
      // A16.15 dış hedefte apply_effect için outcome üretmez ("GM savaş kaydında yönetilmeli"); burada üretilir.
      outcome = { kind: 'apply_effect', name: itemName, source: itemName, effects: legacyEffectsToGrants(resolution.effects), description: str(resolution.description) };
    }
    if (!outcome) return null;
    outcome.targetScope = 'selected';
    if (resolution.duration && !outcome.duration) outcome.duration = str(resolution.duration);
    if (outcome.kind === 'apply_effect' || outcome.kind === 'effect_applied') { if (!outcome.name) outcome.name = itemName; if (resolution.duration) outcome.duration = str(resolution.duration); }
    if (sourceActorId !== undefined) outcome.sourceActorId = sourceActorId;
    return outcome;
  }

  // ------------------------------------------------------------ deterministik saat olayları
  // Aynı snapshot farkı her istemcide AYNI eventId'leri üretir → ledger çok istemcili tekrarı engeller.
  function buildClockEventPlan(prevCtx, nextCtx, combatants, roomCode) {
    var plan = [];
    if (!prevCtx || !nextCtx) return plan; // ilk yükleme: fark yok
    var list = (combatants || []).filter(function (c) { return c.lifecycle && c.lifecycle.state !== 'removed'; });
    var before = prevCtx.combat, after = nextCtx.combat;
    var t = nextCtx.gameTimeSeconds;
    var src = { actorId: null, name: 'Savaş saati (otomatik)', itemInstanceId: null, effectId: null };
    function ev(type, c, hashParts, round, turnId, payload) {
      return { targetActorId: c.actorId, event: { schemaVersion: 1, eventId: type + ':' + hash64(hashParts.join('|')) + ':' + c.actorId, eventType: type, roomCode: roomCode || nextCtx.roomCode || prevCtx.roomCode, targetActorId: c.actorId, source: src, occurredAtGameTimeSeconds: t, turnId: turnId, round: round, payload: payload } };
    }
    var turnChanged = before.turnId !== after.turnId || before.active !== after.active || before.currentActorId !== after.currentActorId || before.round !== after.round;
    if (turnChanged && before.active && before.currentActorId) list.forEach(function (c) { plan.push(ev('turn_ended', c, ['te', before.turnId, before.round, before.currentActorId], before.round, before.turnId, { actorId: before.currentActorId })); });
    if (nextCtx.gameTimeSeconds > prevCtx.gameTimeSeconds) list.forEach(function (c) { plan.push(ev('time_advanced', c, ['ta', prevCtx.gameTimeSeconds, nextCtx.gameTimeSeconds], after.active ? after.round : 0, after.active ? after.turnId : '', { fromGameTimeSeconds: prevCtx.gameTimeSeconds, toGameTimeSeconds: nextCtx.gameTimeSeconds })); });
    if (before.active && !after.active) list.forEach(function (c) { plan.push(ev('combat_ended', c, ['ce', before.turnId, before.round], before.round, before.turnId, {})); });
    if (after.active && (!before.active || after.round > before.round)) list.forEach(function (c) { plan.push(ev('round_started', c, ['rs', after.turnId, after.round], after.round, after.turnId, {})); });
    if (after.active && turnChanged && after.currentActorId) list.forEach(function (c) { plan.push(ev('turn_started', c, ['ts', after.turnId, after.round, after.currentActorId], after.round, after.turnId, { actorId: after.currentActorId })); });
    return plan;
  }

  // ------------------------------------------------------------ fabrika
  function createAdapter(options) {
    var opts = options || {};
    var engine = opts.engine || getDefaultEngine();
    if (!engine) throw AdapterError('ENGINE_REQUIRED', 'Motor (GMCombatantEngineV1) bulunamadı.');
    if (typeof opts.rpc !== 'function') throw AdapterError('RPC_REQUIRED', 'rpc(name,args,options) fonksiyonu enjekte edilmeli.');
    var rpc = opts.rpc;
    var getSession = typeof opts.session === 'function' ? opts.session : function () { return opts.session; };
    var maxRetries = Number.isInteger(opts.maxRetries) && opts.maxRetries >= 0 ? opts.maxRetries : 3;

    function memberSession() {
      var s = getSession() || {};
      if (!s.code || !s.inviteKey || !s.memberId) throw AdapterError('SESSION_INCOMPLETE', 'Oturumda oda kodu, davet anahtarı ve üye kimliği gerekli.');
      return s;
    }
    function gmSession() {
      var s = memberSession();
      if (!s.gmKey) throw AdapterError('GM_KEY_REQUIRED', 'Bu işlem yalnızca GM anahtarı olan oda sahibine açıktır.');
      return s;
    }
    async function call(name, args) {
      try { return await rpc(name, args, { timeoutMs: 25000 }); }
      catch (err) { var e = AdapterError('RPC_FAILED', (err && err.message) || String(err), { rpc: name }); e.cause = err; throw e; }
    }

    async function listCombatants() {
      var s = memberSession();
      var data = await call(RPC.GET, { p_room_code: s.code, p_invite_key: s.inviteKey, p_member_id: s.memberId });
      if (!isObj(data) || data.room_code !== s.code) throw AdapterError('ROOM_MISMATCH', 'RPC yanıtı başka bir odaya ait (veya oda kodu yok); reddedildi.');
      if (!Array.isArray(data.combatants)) throw AdapterError('RESPONSE_INVALID', 'RPC yanıtında combatants dizisi yok.');
      var seen = new Set();
      data.combatants.forEach(function (c) {
        var v = engine.validateCombatant(c);
        if (!v.valid) throw AdapterError('COMBATANT_INVALID', 'Sunucudan geçersiz savaşçı kaydı geldi: ' + (c && c.actorId) + ' — ' + v.errors[0].path + ' ' + v.errors[0].message);
        if (seen.has(c.actorId)) throw AdapterError('DUPLICATE_ACTOR_ID', 'Odada yinelenen savaşçı kimliği: ' + c.actorId);
        seen.add(c.actorId);
      });
      return { roomCode: data.room_code, combatants: data.combatants.map(clone) };
    }

    async function resolveTarget(targetRef, snapshot) {
      var needsCombatants = isObj(targetRef) && targetRef.kind === 'combatant';
      var combatants = needsCombatants ? (await listCombatants()).combatants : [];
      return resolveTargetRef(targetRef, { snapshot: snapshot, combatants: combatants, engine: engine });
    }

    function rejection(code, message, extra) { return Object.assign({ ok: false, status: 'rejected', code: code, message: message, notices: [], emittedEvents: [], pendingSaves: [], blocked: [], assumptions: [] }, extra || {}); }

    function alreadyApplied(resp, event, attempts) {
      var prev = resp.result || {};
      return { ok: true, status: 'already_applied', code: String(resp.code || 'already_applied').toUpperCase(), combatant: resp.combatant, changed: false, notices: Array.isArray(prev.notices) ? prev.notices : [], emittedEvents: Array.isArray(prev.emittedEvents) ? prev.emittedEvents : [], pendingSaves: Array.isArray(prev.pendingSaves) ? prev.pendingSaves : [], blocked: prev.blocked || [], assumptions: prev.assumptions || [], previous: prev, attempts: attempts, event: event };
    }

    // Tek savaşçıya olay uygula: yerel hesapla → RPC → stale ise yeniden yükle/tekrar dene (aynı eventId ile; güvenli).
    async function submit(actorId, build, submitOpts) {
      var skipNoChange = !!(submitOpts && submitOpts.skipNoChange);
      var attempts = 0;
      for (;;) {
        attempts++;
        var s = memberSession();
        var list = (await listCombatants()).combatants;
        var cur = list.filter(function (c) { return c.actorId === actorId; });
        if (cur.length !== 1) return rejection(cur.length ? 'TARGET_DUPLICATE_ID' : 'TARGET_NOT_FOUND', 'Savaşçı bulunamadı/yinelenmiş: ' + actorId, { attempts: attempts });
        var local = build(cur[0]);
        if (!local.ok) {
          // Yerel hesap reddedildi. Aynı olay daha önce uygulanmış olabilir (ör. yeniden deneme: kayıt artık güncel, aynı eventId'yi
          // ikinci kez uygulamak yerel doğrulamada çakışır). Sunucunun ledger'ına yazmayan bir PROBE ile tekrar olup olmadığına bakılır.
          if (local.event && engine.validateEvent(local.event).valid && local.event.targetActorId === actorId) {
            var pr = await call(RPC.APPLY, { p_room_code: s.code, p_invite_key: s.inviteKey, p_member_id: s.memberId, p_gm_key: GM_ONLY_EVENT_TYPES.indexOf(local.event.eventType) >= 0 ? (s.gmKey || null) : null, p_event: local.event, p_expected_revision: cur[0].revision, p_next_combatant: null, p_result: {} });
            if (isObj(pr) && pr.status === 'already_applied') return alreadyApplied(pr, local.event, attempts);
          }
          return Object.assign({}, local, { attempts: attempts });
        }
        if (local.status === 'no_change' && skipNoChange) return Object.assign({}, local, { attempts: attempts, skippedRpc: true });
        var type = local.event.eventType;
        var useGm = GM_ONLY_EVENT_TYPES.indexOf(type) >= 0;
        if (useGm) gmSession();
        var resp = await call(RPC.APPLY, { p_room_code: s.code, p_invite_key: s.inviteKey, p_member_id: s.memberId, p_gm_key: useGm ? s.gmKey : null, p_event: local.event, p_expected_revision: cur[0].revision, p_next_combatant: local.combatant, p_result: local.ledgerEntry ? local.ledgerEntry.result : {} });
        if (!isObj(resp)) throw AdapterError('RESPONSE_INVALID', 'apply RPC yanıtı nesne değil.');
        if (resp.status === 'stale_revision') {
          if (attempts > maxRetries) return rejection('STALE_REVISION_EXHAUSTED', 'Eşzamanlı güncelleme nedeniyle ' + attempts + ' denemede uygulanamadı.', { attempts: attempts });
          continue;
        }
        if (resp.status === 'applied') return Object.assign({}, local, { ok: true, status: local.status === 'no_change' ? 'no_change' : 'applied', combatant: resp.combatant, revision: resp.revision, attempts: attempts, serverResult: resp });
        if (resp.status === 'already_applied') return alreadyApplied(resp, local.event, attempts);
        return rejection(String(resp.code || resp.status || 'RPC_REJECTED').toUpperCase(), str(resp.message) || 'Sunucu olayı reddetti.', { attempts: attempts, serverResult: resp });
      }
    }

    function clockCtx(snapshot) { return snapshot ? readClockContext(snapshot) : { roomCode: str(memberSession().code), gameTimeSeconds: 0, combat: null, round: 0, turnId: '', currentActorId: '' }; }

    // A16.15 eşya sonucunu hedefe yönlendir. Oyuncu → mevcut A16.15 akışı (adapter yazmaz). Savaşçı → motor + RPC.
    async function routeOutcome(args) {
      var a = args || {};
      var target = await resolveTarget(a.targetRef, a.snapshot);
      if (!target.ok) return rejection(target.code, target.message);
      if (target.kind === 'player') {
        return { ok: true, status: 'routed_to_player', route: 'player', playerId: target.playerId, applied: false, note: 'Oyuncu hedefleri mevcut A16.15 akışıyla işlenir (inventoryApplyResolvedOutcome + persistCharacterRecord); adapter oyuncu kaydına yazmaz.', notices: [], emittedEvents: [], pendingSaves: [], blocked: [], assumptions: [] };
      }
      var eventId = a.eventId;
      if (!eventId) {
        if (!a.actionRunId) return rejection('EVENT_ID_REQUIRED', 'eventId (veya türetmek için actionRunId) zorunlu; cihaz saatiyle kimlik üretilmez.');
        eventId = engine.makeEventId(['item', a.actionRunId, target.actorId, a.outcome && a.outcome.kind]);
      }
      var ctx = clockCtx(a.snapshot);
      var base = { eventId: eventId, actionRunId: a.actionRunId, roomCode: ctx.roomCode || str(memberSession().code), gameTimeSeconds: ctx.gameTimeSeconds, round: ctx.round, turnId: ctx.turnId, combat: ctx.combat, source: a.source || { actorId: memberSession().memberId, name: a.outcome && a.outcome.source || 'Eşya etkisi', itemInstanceId: null, effectId: null } };
      var res = await submit(target.actorId, function (cur) { return engine.applyOutcomeToCombatant(cur, a.outcome, base); });
      res.route = 'combatant'; res.targetActorId = target.actorId;
      return res;
    }

    // Doğrudan şema olayı (ör. GM'nin elle gönderdiği olay).
    async function applyEvent(args) {
      var a = args || {};
      return submit(a.actorId, function (cur) { return engine.applyEvent(cur, a.event, { combat: a.combat || null }); });
    }

    // Snapshot farkından saat olaylarını üret ve (GM anahtarıyla) uygula. Bekleyen kurtarmalar çağırana döner.
    async function dispatchClockEvents(args) {
      var a = args || {};
      gmSession();
      var prev = a.previousSnapshot ? readClockContext(a.previousSnapshot) : null;
      var next = readClockContext(a.nextSnapshot);
      var list = (await listCombatants()).combatants;
      var plan = buildClockEventPlan(prev, next, list, next.roomCode);
      var summary = { planned: plan.length, applied: 0, noChange: 0, alreadyApplied: 0, rejected: [], pendingSaves: [], notices: [], emittedEvents: [] };
      for (var i = 0; i < plan.length; i++) {
        var item = plan[i];
        var r = await submit(item.targetActorId, function (cur) { return engine.applyEvent(cur, item.event, { combat: next.combat }); }, { skipNoChange: true });
        if (r.status === 'applied') summary.applied++; else if (r.status === 'no_change') summary.noChange++; else if (r.status === 'already_applied') summary.alreadyApplied++; else summary.rejected.push({ eventId: item.event.eventId, code: r.code, message: r.message });
        (r.pendingSaves || []).forEach(function (p) { summary.pendingSaves.push(Object.assign({ targetActorId: item.targetActorId }, p)); });
        (r.notices || []).forEach(function (n) { summary.notices.push(n); });
        (r.emittedEvents || []).forEach(function (e) { summary.emittedEvents.push(e); });
      }
      return summary;
    }

    // GM: ekle/güncelle. expectedRevision: yeni kayıt için null, güncelleme için mevcut revizyon.
    async function upsertCombatant(record, expectedRevision) {
      var s = gmSession();
      var v = engine.validateCombatant(record);
      if (!v.valid) return rejection('COMBATANT_INVALID', v.errors[0].path + ' ' + v.errors[0].message, { errors: v.errors });
      var resp = await call(RPC.UPSERT, { p_room_code: s.code, p_gm_key: s.gmKey, p_combatant: record, p_expected_revision: expectedRevision === undefined ? null : expectedRevision });
      if (resp && resp.status === 'saved') return { ok: true, status: 'saved', combatant: resp.combatant, revision: resp.revision };
      return rejection(String((resp && (resp.code || resp.status)) || 'RPC_REJECTED').toUpperCase(), str(resp && resp.message) || 'Sunucu kaydı reddetti.', { serverResult: resp });
    }
    async function removeCombatant(actorId, expectedRevision) {
      var s = gmSession();
      if (!engine.isActorId(actorId)) return rejection('TARGET_REF_INVALID', 'actorId npc:<slug> biçiminde olmalı.');
      var resp = await call(RPC.REMOVE, { p_room_code: s.code, p_gm_key: s.gmKey, p_actor_id: actorId, p_expected_revision: expectedRevision });
      if (resp && resp.status === 'removed') return { ok: true, status: 'removed', combatant: resp.combatant, revision: resp.revision };
      return rejection(String((resp && (resp.code || resp.status)) || 'RPC_REJECTED').toUpperCase(), str(resp && resp.message) || 'Sunucu silmeyi reddetti.', { serverResult: resp });
    }

    return { listCombatants: listCombatants, resolveTarget: resolveTarget, routeOutcome: routeOutcome, applyEvent: applyEvent, dispatchClockEvents: dispatchClockEvents, upsertCombatant: upsertCombatant, removeCombatant: removeCombatant };
  }

  return {
    RPC: RPC, MEMBER_EVENT_TYPES: MEMBER_EVENT_TYPES, GM_ONLY_EVENT_TYPES: GM_ONLY_EVENT_TYPES, MAX_ORDER: MAX_ORDER, AdapterError: AdapterError,
    createAdapter: createAdapter, resolveTargetRef: resolveTargetRef, readClockContext: readClockContext, normalizeCombatLite: normalizeCombatLite, normalizeGmMemoryLite: normalizeGmMemoryLite,
    proposeOrderEntry: proposeOrderEntry, linkCombatOrder: linkCombatOrder, checkCombatStartRules: checkCombatStartRules,
    legacyEffectsToGrants: legacyEffectsToGrants, buildOutcomeFromAction: buildOutcomeFromAction, buildClockEventPlan: buildClockEventPlan, hash64: hash64
  };
});
