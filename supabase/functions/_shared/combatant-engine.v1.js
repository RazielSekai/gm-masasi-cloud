/*!
 * GM Masası A16.16 — Ortak Savaşçı / Hedef Motoru: SAF MEKANİK ÇEKİRDEK (v1)
 *
 * Kurallar:
 *  - Ağ, DOM, Supabase, Date.now(), Math.random() KULLANMAZ. Aynı girdi → aynı çıktı.
 *  - Girdi nesnelerini DEĞİŞTİRMEZ (derin kopya üzerinde çalışır).
 *  - Savaş sırasını (round/turnIndex/currentActorId/turnId) SAHİPLENMEZ; yalnızca olayla gelen
 *    değerleri okur. Tek otorite gm_memory.combat'tır.
 *  - Oyuncu karakterini işlemez (dnd_players.character A16.15'te kalır).
 *  - Tarayıcıda window.GMCombatantEngineV1, Node'da require() ile erişilir (UMD).
 *
 * Hasar semantiği A16.15 resolveIncomingDamageEvents() ile bire bir aynıdır; eşitlik
 * tests/ altında A16.15'ten birebir alınan fonksiyon alıntılarıyla kanıtlanır.
 */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.GMCombatantEngineV1 = factory();
})(typeof globalThis !== 'undefined' ? globalThis : (typeof self !== 'undefined' ? self : this), function () {
  'use strict';

  var VERSION = '1.0.0';
  var SCHEMA_VERSION = 1;
  var SECONDS_PER_ROUND = 6;

  var ABILITIES = ['str', 'dex', 'con', 'int', 'wis', 'cha'];
  var ACTOR_ID_RE = /^npc:[a-z0-9][a-z0-9_-]{1,78}$/;
  var CONDITION_IDS = ['blinded', 'charmed', 'deafened', 'exhaustion', 'frightened', 'grappled', 'incapacitated', 'invisible', 'paralyzed', 'petrified', 'poisoned', 'prone', 'restrained', 'stunned', 'unconscious', 'other'];
  var EVENT_TYPES = ['damage', 'healing', 'temporary_hp', 'condition_add', 'condition_remove', 'saving_throw_resolved', 'turn_started', 'turn_ended', 'round_started', 'time_advanced', 'effect_expired', 'combat_ended', 'damage_and_condition', 'effect_applied'];
  var DURATION_KINDS = ['instant', 'seconds', 'rounds', 'until_event', 'permanent', 'manual'];
  var END_EVENTS = ['turn_started', 'turn_ended', 'round_started', 'round_ended', 'combat_ended', 'movement', 'attacked', 'spell_cast', 'manual'];
  var RESOURCE_RESETS = ['none', 'turn_start', 'round_start', 'short_rest', 'long_rest', 'dawn', 'manual'];
  var ZERO_HP_POLICIES = ['dead', 'unconscious', 'defeated', 'death_saves', 'manual'];
  var LIFECYCLE_STATES = ['active', 'unconscious', 'dead', 'defeated', 'removed'];
  var LIMITS = { conditions: 40, activeEffects: 60, resources: 40, processedEventIds: 200 };

  var CONDITION_LABELS_TR = {
    blinded: 'Kör', charmed: 'Cezbedilmiş', deafened: 'Sağır', exhaustion: 'Bitkin', frightened: 'Korkmuş',
    grappled: 'Kavranmış', incapacitated: 'Etkisiz', invisible: 'Görünmez', paralyzed: 'Felçli', petrified: 'Taşlaşmış',
    poisoned: 'Zehirlenmiş', prone: 'Yere Serilmiş', restrained: 'Kısıtlanmış', stunned: 'Sersemlemiş', unconscious: 'Bilinçsiz'
  };

  // ---------------------------------------------------------------- yardımcılar
  function clone(x) { return x === undefined ? undefined : JSON.parse(JSON.stringify(x)); }
  function isObj(x) { return x !== null && typeof x === 'object' && !Array.isArray(x); }
  function isInt(x) { return typeof x === 'number' && Number.isInteger(x); }
  function intIn(x, min, max) { return isInt(x) && x >= min && x <= max; }
  function clampNum(n, min, max) { n = Number(n); if (!Number.isFinite(n)) n = min; return Math.min(max, Math.max(min, n)); }
  function toInt(x, fallback) { var n = Number(x); return Number.isFinite(n) ? Math.floor(n) : (fallback === undefined ? 0 : fallback); }
  function str(x) { return typeof x === 'string' ? x : (x === null || x === undefined ? '' : String(x)); }

  // A16.15 normalizeFeatSearch ile aynı: tr-TR küçük harf, aksan sil, ı→i.
  function normalizeText(value) {
    return String(value || '').toLocaleLowerCase('tr-TR').normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/ı/g, 'i');
  }
  function slug(value) {
    return normalizeText(value).replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 56) || 'x';
  }

  var DAMAGE_TYPE_ALIASES = {
    asit: 'acid', soguk: 'cold', ates: 'fire', kuvvet: 'force', guc: 'force', yildirim: 'lightning', nekrotik: 'necrotic',
    zehir: 'poison', psisik: 'psychic', isinim: 'radiant', radyant: 'radiant', 'gok gurultusu': 'thunder', ses: 'thunder',
    ezme: 'bludgeoning', delme: 'piercing', kesme: 'slashing', 'buyusuz': 'nonmagical', 'buyulu olmayan': 'nonmagical'
  };
  function resolveDamageType(value) {
    var n = normalizeText(value).trim();
    return DAMAGE_TYPE_ALIASES[n] || n;
  }

  var CONDITION_ALIASES = (function () {
    var m = {};
    function add(id, names) { names.forEach(function (n) { m[normalizeText(n)] = id; }); }
    add('blinded', ['blinded', 'kor', 'korluk']);
    add('charmed', ['charmed', 'cezbedilmis']);
    add('deafened', ['deafened', 'sagir', 'sagirlik']);
    add('exhaustion', ['exhaustion', 'bitkin', 'bitkinlik']);
    add('frightened', ['frightened', 'korkmus']);
    add('grappled', ['grappled', 'kavranmis', 'yakalanmis', 'tutulmus']);
    add('incapacitated', ['incapacitated', 'etkisiz']);
    add('invisible', ['invisible', 'gorunmez']);
    add('paralyzed', ['paralyzed', 'felcli', 'felc']);
    add('petrified', ['petrified', 'taslasmis']);
    add('poisoned', ['poisoned', 'zehirlenmis']);
    add('prone', ['prone', 'yere serilmis', 'yatan', 'yatmis']);
    add('restrained', ['restrained', 'kisitlanmis']);
    add('stunned', ['stunned', 'sersemlemis']);
    add('unconscious', ['unconscious', 'bilincsiz', 'baygin']);
    return m;
  })();

  // Durum adı (kanonik id, Türkçe veya İngilizce) → {conditionId, displayName}
  function resolveConditionName(name) {
    var raw = str(name).trim();
    var n = normalizeText(raw);
    if (CONDITION_ALIASES[n]) {
      var id = CONDITION_ALIASES[n];
      return { conditionId: id, displayName: CONDITION_LABELS_TR[id] };
    }
    return { conditionId: 'other', displayName: raw.slice(0, 60) };
  }
  function isActorId(x) { return typeof x === 'string' && x.length <= 83 && ACTOR_ID_RE.test(x); }
  function abilityModifier(score) { return Math.floor((Number(score) - 10) / 2); }

  // ---------------------------------------------------------------- süre ayrıştırma / kurma
  function parseDurationText(text) {
    var n = normalizeText(text);
    if (!n.trim()) return { kind: 'manual' };
    if (/kal[i]?ci|permanent/.test(n)) return { kind: 'permanent' };
    var m = n.match(/(\d+)\s*(tur|raund|round|rounds|dakika|minute|minutes|saat|hour|hours|gun|day|days|saniye|second|seconds)/);
    if (!m) return { kind: 'manual' };
    var amount = parseInt(m[1], 10), unit = m[2];
    if (/^(tur|raund|round|rounds)$/.test(unit)) return { kind: 'rounds', amount: amount };
    var mult = /^(dakika|minute|minutes)$/.test(unit) ? 60 : /^(saat|hour|hours)$/.test(unit) ? 3600 : /^(gun|day|days)$/.test(unit) ? 86400 : 1;
    return { kind: 'seconds', amount: amount * mult };
  }

  // Eşya sonucundaki süre bilgisinden (öncelik sırasıyla) kısmi süre belirtimi üretir.
  function buildDurationFromOutcome(outcome) {
    if (isObj(outcome.durationSpec)) return clone(outcome.durationSpec);
    if (toInt(outcome.durationRounds) > 0) return { kind: 'rounds', amount: toInt(outcome.durationRounds) };
    if (toInt(outcome.durationSeconds) > 0) return { kind: 'seconds', amount: toInt(outcome.durationSeconds) };
    if (outcome.duration) return parseDurationText(outcome.duration);
    return { kind: 'manual' };
  }

  // Sıra bilgisine göre, aktörün SONRAKİ turunun bu round'da hâlâ gelecekte olup olmadığı.
  // Kural ("sonraki turun başı/sonu"): şu an sırası olan aktörün KENDİ turu sayılmaz → bir sonraki round'dan sayılır.
  function actorTurnPending(combat, actorId) {
    if (!combat || combat.active === false || !Array.isArray(combat.order)) return { known: false, pending: false };
    var idx = -1;
    for (var i = 0; i < combat.order.length; i++) if (combat.order[i] && combat.order[i].actorId === actorId) { idx = i; break; }
    if (idx < 0) return { known: false, pending: false };
    var cur = toInt(combat.turnIndex, 0);
    return { known: true, pending: idx > cur };
  }

  // Kısmi süre → tam şema süresi. Hata: {error: 'mesaj'}.
  function completeDuration(spec, now, round, combat) {
    var s = isObj(spec) ? spec : {};
    var kind = s.kind;
    if (DURATION_KINDS.indexOf(kind) < 0) return { error: 'Geçersiz süre türü: ' + str(kind) };
    var d = {
      kind: kind,
      amount: s.amount === undefined ? null : s.amount,
      unit: s.unit === undefined ? null : s.unit,
      endEvent: s.endEvent === undefined ? null : s.endEvent,
      endActorId: s.endActorId === undefined ? null : s.endActorId,
      endTiming: s.endTiming === undefined ? null : s.endTiming,
      expiresAtGameTimeSeconds: s.expiresAtGameTimeSeconds === undefined ? null : s.expiresAtGameTimeSeconds,
      expiresAtRound: s.expiresAtRound === undefined ? null : s.expiresAtRound
    };
    var assumption = null;
    if (kind === 'instant') return { error: 'Anlık (instant) süre durum/etki kaydı için geçerli değil.' };
    if (kind === 'seconds') {
      if (d.amount === null && d.expiresAtGameTimeSeconds !== null) { d.amount = Math.max(0, d.expiresAtGameTimeSeconds - now); }
      if (!isInt(d.amount) || d.amount <= 0) return { error: 'seconds süresi için amount > 0 gerekli.' };
      d.unit = 'seconds'; d.expiresAtGameTimeSeconds = now + d.amount;
    } else if (kind === 'rounds') {
      if (!isInt(d.amount) || d.amount <= 0) return { error: 'rounds süresi için amount > 0 gerekli.' };
      d.unit = 'rounds';
      if (d.endEvent && ['turn_started', 'turn_ended', 'round_started', 'round_ended'].indexOf(d.endEvent) < 0) return { error: 'rounds süresi yalnızca turn_started/turn_ended/round_started/round_ended ile birleşebilir.' };
      if ((d.endEvent === 'turn_started' || d.endEvent === 'turn_ended') && !d.endActorId) return { error: 'turn_started/turn_ended bitişi için endActorId zorunlu.' };
      if (d.endEvent === 'turn_started' || d.endEvent === 'turn_ended') {
        var p = actorTurnPending(combat, d.endActorId);
        if (!p.known) assumption = 'Sıra bilgisi yok/aktör bulunamadı: süre, uygulama round\'unun SONRAKİ round\'undan başlayarak sayıldı (daha uzun sürme tarafında güvenli varsayım).';
        d.expiresAtRound = (p.pending ? round : round + 1) + d.amount - 1;
      } else {
        d.expiresAtRound = round + d.amount;
      }
    } else if (kind === 'until_event') {
      if (END_EVENTS.indexOf(d.endEvent) < 0) return { error: 'until_event süresi için geçerli endEvent gerekli.' };
      if ((d.endEvent === 'turn_started' || d.endEvent === 'turn_ended') && !d.endActorId) return { error: 'turn_started/turn_ended bitişi için endActorId zorunlu.' };
      d.unit = null; d.amount = null;
    } else { // permanent | manual
      d.amount = null; d.unit = null; d.endEvent = null; d.endActorId = null; d.endTiming = null; d.expiresAtGameTimeSeconds = null; d.expiresAtRound = null;
    }
    return { duration: d, assumption: assumption };
  }

  // Bir süre kaydı, gelen olayla sona ermeli mi? (saf, round/zaman karşılaştırması)
  function durationEndsOn(rec, durationOwner, event, now) {
    var d = rec.duration;
    if (!d) return false;
    if (d.kind === 'seconds') return d.expiresAtGameTimeSeconds !== null && d.expiresAtGameTimeSeconds <= now;
    var actor = isObj(event.payload) ? event.payload.actorId : undefined;
    if (d.kind === 'rounds') {
      var applied = rec.appliedAtRound !== undefined ? rec.appliedAtRound : durationOwner.startedAtRound;
      if (d.endEvent === 'turn_started' || d.endEvent === 'turn_ended') {
        if (event.eventType !== d.endEvent || actor !== d.endActorId) return false;
        var thr = d.expiresAtRound !== null && d.expiresAtRound !== undefined ? d.expiresAtRound : (applied === null || applied === undefined ? null : applied + d.amount);
        return thr !== null && event.round >= thr;
      }
      if (event.eventType !== 'round_started') return false;
      var thr2 = d.expiresAtRound !== null && d.expiresAtRound !== undefined ? d.expiresAtRound : (applied === null || applied === undefined ? null : applied + d.amount);
      return thr2 !== null && event.round >= thr2;
    }
    if (d.kind === 'until_event') {
      var ee = d.endEvent === 'round_ended' ? 'round_started' : d.endEvent;
      if (event.eventType !== ee) return false;
      if ((ee === 'turn_started' || ee === 'turn_ended')) return actor === d.endActorId;
      return true;
    }
    return false;
  }

  // ---------------------------------------------------------------- doğrulama (şema ile birebir yapısal + anlamsal)
  function pushErr(errs, path, msg) { errs.push({ path: path, message: msg }); }
  function checkExact(o, req, opt, path, errs) {
    if (!isObj(o)) { pushErr(errs, path, 'nesne olmalı'); return false; }
    req.forEach(function (k) { if (!(k in o)) pushErr(errs, path + '.' + k, 'zorunlu alan eksik'); });
    Object.keys(o).forEach(function (k) { if (req.indexOf(k) < 0 && opt.indexOf(k) < 0) pushErr(errs, path + '.' + k, 'tanımsız alan (additionalProperties=false)'); });
    return true;
  }
  function chkStr(v, min, max, path, errs, nullable) {
    if (v === null && nullable) return;
    if (typeof v !== 'string' || v.length < min || v.length > max) pushErr(errs, path, 'metin ' + min + '..' + max + ' karakter' + (nullable ? ' veya null' : '') + ' olmalı');
  }
  function chkInt(v, min, max, path, errs, nullable) {
    if (v === null && nullable) return;
    if (!intIn(v, min, max)) pushErr(errs, path, 'tam sayı ' + min + '..' + max + (nullable ? ' veya null' : '') + ' olmalı');
  }
  function chkEnum(v, list, path, errs, nullable) {
    if (v === null && nullable) return;
    if (list.indexOf(v) < 0) pushErr(errs, path, 'izinli değerlerden biri olmalı: ' + list.join('|'));
  }
  function chkStrList(v, path, errs, uniq) {
    if (!Array.isArray(v)) { pushErr(errs, path, 'dizi olmalı'); return; }
    v.forEach(function (x, i) { if (typeof x !== 'string') pushErr(errs, path + '[' + i + ']', 'metin olmalı'); });
    if (uniq && new Set(v).size !== v.length) pushErr(errs, path, 'öğeler benzersiz olmalı');
  }
  function validateSource(s, path, errs) {
    if (!checkExact(s, ['actorId', 'name', 'itemInstanceId', 'effectId', 'eventId'], [], path, errs)) return;
    chkStr(s.actorId, 0, 100, path + '.actorId', errs, true); chkStr(s.name, 0, 120, path + '.name', errs);
    chkStr(s.itemInstanceId, 0, 120, path + '.itemInstanceId', errs, true); chkStr(s.effectId, 0, 120, path + '.effectId', errs, true);
    chkStr(s.eventId, 0, 140, path + '.eventId', errs, true);
  }
  function validateDuration(d, path, errs) {
    if (!checkExact(d, ['kind', 'amount', 'unit', 'endEvent', 'endActorId', 'endTiming', 'expiresAtGameTimeSeconds'], ['expiresAtRound'], path, errs)) return;
    chkEnum(d.kind, DURATION_KINDS, path + '.kind', errs); chkInt(d.amount, 0, Infinity, path + '.amount', errs, true);
    chkEnum(d.unit, ['seconds', 'rounds'], path + '.unit', errs, true); chkEnum(d.endEvent, END_EVENTS, path + '.endEvent', errs, true);
    chkStr(d.endActorId, 0, 100, path + '.endActorId', errs, true); chkEnum(d.endTiming, ['before', 'after'], path + '.endTiming', errs, true);
    chkInt(d.expiresAtGameTimeSeconds, 0, Infinity, path + '.expiresAtGameTimeSeconds', errs, true);
    if ('expiresAtRound' in d) chkInt(d.expiresAtRound, 0, Infinity, path + '.expiresAtRound', errs, true);
  }
  function validateCombatant(rec) {
    var errs = [];
    if (!checkExact(rec, ['schemaVersion', 'actorId', 'name', 'entityKind', 'disposition', 'awareOfParty', 'statBlock', 'defenses', 'conditions', 'activeEffects', 'resources', 'lifecycle', 'metadata', 'revision'], [], '$', errs)) return { valid: false, errors: errs };
    if (rec.schemaVersion !== 1) pushErr(errs, '$.schemaVersion', '1 olmalı');
    if (!isActorId(rec.actorId)) pushErr(errs, '$.actorId', 'npc:<slug> biçiminde olmalı (^npc:[a-z0-9][a-z0-9_-]{1,78}$)');
    chkStr(rec.name, 1, 100, '$.name', errs); chkEnum(rec.entityKind, ['npc', 'monster', 'summon'], '$.entityKind', errs);
    chkEnum(rec.disposition, ['friendly', 'neutral', 'hostile'], '$.disposition', errs);
    if (typeof rec.awareOfParty !== 'boolean') pushErr(errs, '$.awareOfParty', 'boolean olmalı');
    chkInt(rec.revision, 0, Infinity, '$.revision', errs);
    // statBlock
    var sb = rec.statBlock;
    if (checkExact(sb, ['armorClass', 'hitPoints', 'abilityScores', 'savingThrowBonuses', 'speed'], ['size', 'creatureType', 'alignment', 'armorClassNotes', 'hitDice', 'skillBonuses', 'proficiencyBonus', 'senses', 'challengeRating', 'passivePerception', 'traits', 'actions'], '$.statBlock', errs)) {
      chkInt(sb.armorClass, 0, 40, '$.statBlock.armorClass', errs);
      if (checkExact(sb.hitPoints, ['current', 'maximum', 'temporary'], [], '$.statBlock.hitPoints', errs)) {
        chkInt(sb.hitPoints.current, 0, 99999, '$.statBlock.hitPoints.current', errs); chkInt(sb.hitPoints.maximum, 1, 99999, '$.statBlock.hitPoints.maximum', errs); chkInt(sb.hitPoints.temporary, 0, 99999, '$.statBlock.hitPoints.temporary', errs);
        if (isInt(sb.hitPoints.current) && isInt(sb.hitPoints.maximum) && sb.hitPoints.current > sb.hitPoints.maximum) pushErr(errs, '$.statBlock.hitPoints.current', 'current, maximum değerini aşamaz');
      }
      if (checkExact(sb.abilityScores, ABILITIES, [], '$.statBlock.abilityScores', errs)) ABILITIES.forEach(function (a) { chkInt(sb.abilityScores[a], 1, 30, '$.statBlock.abilityScores.' + a, errs); });
      if (checkExact(sb.savingThrowBonuses, [], ABILITIES, '$.statBlock.savingThrowBonuses', errs)) Object.keys(sb.savingThrowBonuses).forEach(function (a) { chkInt(sb.savingThrowBonuses[a], -5, 20, '$.statBlock.savingThrowBonuses.' + a, errs); });
      if (checkExact(sb.speed, [], ['walk', 'burrow', 'climb', 'fly', 'swim'], '$.statBlock.speed', errs)) Object.keys(sb.speed).forEach(function (k) { chkInt(sb.speed[k], 0, 1000, '$.statBlock.speed.' + k, errs); });
      if ('size' in sb) chkEnum(sb.size, ['tiny', 'small', 'medium', 'large', 'huge', 'gargantuan', 'unknown'], '$.statBlock.size', errs);
      if ('creatureType' in sb) chkStr(sb.creatureType, 0, 50, '$.statBlock.creatureType', errs, true);
      if ('alignment' in sb) chkStr(sb.alignment, 0, 60, '$.statBlock.alignment', errs, true);
      if ('armorClassNotes' in sb) chkStr(sb.armorClassNotes, 0, 300, '$.statBlock.armorClassNotes', errs, true);
      if ('hitDice' in sb) chkStr(sb.hitDice, 0, 40, '$.statBlock.hitDice', errs, true);
      if ('skillBonuses' in sb) { if (!isObj(sb.skillBonuses)) pushErr(errs, '$.statBlock.skillBonuses', 'nesne olmalı'); else Object.keys(sb.skillBonuses).forEach(function (k) { chkInt(sb.skillBonuses[k], -10, 30, '$.statBlock.skillBonuses.' + k, errs); }); }
      if ('proficiencyBonus' in sb) chkInt(sb.proficiencyBonus, 2, 9, '$.statBlock.proficiencyBonus', errs, true);
      if ('senses' in sb) { if (!isObj(sb.senses)) pushErr(errs, '$.statBlock.senses', 'nesne olmalı'); else Object.keys(sb.senses).forEach(function (k) { var t = typeof sb.senses[k]; if (!(isInt(sb.senses[k]) || t === 'boolean' || t === 'string')) pushErr(errs, '$.statBlock.senses.' + k, 'tam sayı/boolean/metin olmalı'); }); }
      if ('challengeRating' in sb) chkStr(sb.challengeRating, 0, 20, '$.statBlock.challengeRating', errs, true);
      if ('passivePerception' in sb) chkInt(sb.passivePerception, 1, 40, '$.statBlock.passivePerception', errs, true);
      ['traits:40', 'actions:60'].forEach(function (kv) { var k = kv.split(':')[0], mx = Number(kv.split(':')[1]); if (k in sb) { if (!Array.isArray(sb[k]) || sb[k].length > mx || !sb[k].every(isObj)) pushErr(errs, '$.statBlock.' + k, 'en çok ' + mx + ' nesneden oluşan dizi olmalı'); } });
    }
    // defenses
    var df = rec.defenses;
    if (checkExact(df, ['damageResistances', 'damageImmunities', 'damageVulnerabilities', 'conditionImmunities'], ['allDamageResistance', 'nonmagicalDamageResistance'], '$.defenses', errs)) {
      ['damageResistances', 'damageImmunities', 'damageVulnerabilities', 'conditionImmunities'].forEach(function (k) { chkStrList(df[k], '$.defenses.' + k, errs, true); });
      ['allDamageResistance', 'nonmagicalDamageResistance'].forEach(function (k) { if (k in df && typeof df[k] !== 'boolean') pushErr(errs, '$.defenses.' + k, 'boolean olmalı'); });
    }
    // conditions
    if (!Array.isArray(rec.conditions) || rec.conditions.length > LIMITS.conditions) pushErr(errs, '$.conditions', 'en çok ' + LIMITS.conditions + ' kayıtlık dizi olmalı');
    else {
      var cids = new Set();
      rec.conditions.forEach(function (c, i) {
        var p = '$.conditions[' + i + ']';
        if (!checkExact(c, ['id', 'conditionId', 'source', 'appliedAtGameTimeSeconds', 'appliedAtRound', 'duration', 'saveToEnd'], ['displayName'], p, errs)) return;
        chkStr(c.id, 1, 140, p + '.id', errs); if (cids.has(c.id)) pushErr(errs, p + '.id', 'koşul kayıt kimliği tekrarlanmış'); cids.add(c.id);
        chkEnum(c.conditionId, CONDITION_IDS, p + '.conditionId', errs);
        if ('displayName' in c) chkStr(c.displayName, 0, 60, p + '.displayName', errs, true);
        validateSource(c.source, p + '.source', errs); chkInt(c.appliedAtGameTimeSeconds, 0, Infinity, p + '.appliedAtGameTimeSeconds', errs); chkInt(c.appliedAtRound, 0, Infinity, p + '.appliedAtRound', errs, true);
        validateDuration(c.duration, p + '.duration', errs);
        if (c.saveToEnd !== null) {
          if (checkExact(c.saveToEnd, ['ability', 'dc', 'timing', 'repeat', 'endsOnSuccess'], [], p + '.saveToEnd', errs)) {
            chkEnum(c.saveToEnd.ability, ABILITIES, p + '.saveToEnd.ability', errs); chkInt(c.saveToEnd.dc, 1, 40, p + '.saveToEnd.dc', errs);
            chkEnum(c.saveToEnd.timing, ['turn_start', 'turn_end', 'round_end', 'event'], p + '.saveToEnd.timing', errs);
            if (typeof c.saveToEnd.repeat !== 'boolean') pushErr(errs, p + '.saveToEnd.repeat', 'boolean olmalı');
            if (typeof c.saveToEnd.endsOnSuccess !== 'boolean') pushErr(errs, p + '.saveToEnd.endsOnSuccess', 'boolean olmalı');
          }
        }
      });
    }
    // activeEffects
    if (!Array.isArray(rec.activeEffects) || rec.activeEffects.length > LIMITS.activeEffects) pushErr(errs, '$.activeEffects', 'en çok ' + LIMITS.activeEffects + ' kayıtlık dizi olmalı');
    else {
      var eids = new Set();
      rec.activeEffects.forEach(function (e, i) {
        var p = '$.activeEffects[' + i + ']';
        if (!checkExact(e, ['id', 'name', 'source', 'startedAtGameTimeSeconds', 'duration', 'effect', 'eventState'], [], p, errs)) return;
        chkStr(e.id, 1, 140, p + '.id', errs); if (eids.has(e.id)) pushErr(errs, p + '.id', 'etki kimliği tekrarlanmış'); eids.add(e.id);
        chkStr(e.name, 1, 120, p + '.name', errs); validateSource(e.source, p + '.source', errs); chkInt(e.startedAtGameTimeSeconds, 0, Infinity, p + '.startedAtGameTimeSeconds', errs);
        validateDuration(e.duration, p + '.duration', errs);
        if (!isObj(e.effect)) pushErr(errs, p + '.effect', 'nesne olmalı');
        if (checkExact(e.eventState, ['processedEventIds', 'triggeredTurnKeys'], [], p + '.eventState', errs)) {
          if (!Array.isArray(e.eventState.processedEventIds) || e.eventState.processedEventIds.length > LIMITS.processedEventIds || !e.eventState.processedEventIds.every(function (x) { return typeof x === 'string' && x.length <= 140; }) || new Set(e.eventState.processedEventIds).size !== e.eventState.processedEventIds.length) pushErr(errs, p + '.eventState.processedEventIds', 'en çok 200 benzersiz metin içeren dizi olmalı');
          if (!isObj(e.eventState.triggeredTurnKeys) || !Object.keys(e.eventState.triggeredTurnKeys).every(function (k) { var v = e.eventState.triggeredTurnKeys[k]; return typeof v === 'string' && v.length <= 100; })) pushErr(errs, p + '.eventState.triggeredTurnKeys', 'metin değerli nesne olmalı');
        }
      });
    }
    // resources
    if (!Array.isArray(rec.resources) || rec.resources.length > LIMITS.resources) pushErr(errs, '$.resources', 'en çok ' + LIMITS.resources + ' kayıtlık dizi olmalı');
    else rec.resources.forEach(function (r, i) {
      var p = '$.resources[' + i + ']';
      if (!checkExact(r, ['id', 'label', 'current', 'maximum', 'reset'], [], p, errs)) return;
      chkStr(r.id, 1, 100, p + '.id', errs); chkStr(r.label, 1, 80, p + '.label', errs); chkInt(r.current, 0, 9999, p + '.current', errs); chkInt(r.maximum, 0, 9999, p + '.maximum', errs); chkEnum(r.reset, RESOURCE_RESETS, p + '.reset', errs);
      if (isInt(r.current) && isInt(r.maximum) && r.current > r.maximum) pushErr(errs, p + '.current', 'current, maximum değerini aşamaz');
    });
    // lifecycle + metadata
    if (checkExact(rec.lifecycle, ['state', 'zeroHpPolicy', 'removedAtGameTimeSeconds'], [], '$.lifecycle', errs)) {
      chkEnum(rec.lifecycle.state, LIFECYCLE_STATES, '$.lifecycle.state', errs); chkEnum(rec.lifecycle.zeroHpPolicy, ZERO_HP_POLICIES, '$.lifecycle.zeroHpPolicy', errs); chkInt(rec.lifecycle.removedAtGameTimeSeconds, 0, Infinity, '$.lifecycle.removedAtGameTimeSeconds', errs, true);
    }
    var md = rec.metadata;
    if (checkExact(md, ['loreNpcKey', 'sourceBook', 'sourcePage', 'notes', 'createdByMemberId', 'updatedByMemberId'], [], '$.metadata', errs)) {
      chkStr(md.loreNpcKey, 0, 100, '$.metadata.loreNpcKey', errs, true); chkStr(md.sourceBook, 0, 100, '$.metadata.sourceBook', errs, true);
      if (!(md.sourcePage === null || typeof md.sourcePage === 'string' || isInt(md.sourcePage))) pushErr(errs, '$.metadata.sourcePage', 'metin, tam sayı veya null olmalı');
      chkStr(md.notes, 0, 2000, '$.metadata.notes', errs); chkStr(md.createdByMemberId, 0, 100, '$.metadata.createdByMemberId', errs, true); chkStr(md.updatedByMemberId, 0, 100, '$.metadata.updatedByMemberId', errs, true);
    }
    return { valid: errs.length === 0, errors: errs };
  }

  function validateEvent(ev) {
    var errs = [];
    if (!checkExact(ev, ['schemaVersion', 'eventId', 'eventType', 'roomCode', 'targetActorId', 'source', 'occurredAtGameTimeSeconds', 'turnId', 'round', 'payload'], ['actionRunId'], '$', errs)) return { valid: false, errors: errs };
    if (ev.schemaVersion !== 1) pushErr(errs, '$.schemaVersion', '1 olmalı');
    chkStr(ev.eventId, 8, 140, '$.eventId', errs); chkEnum(ev.eventType, EVENT_TYPES, '$.eventType', errs);
    chkStr(ev.roomCode, 1, 40, '$.roomCode', errs);
    if (!isActorId(ev.targetActorId)) pushErr(errs, '$.targetActorId', 'npc:<slug> biçiminde olmalı');
    if (checkExact(ev.source, ['actorId', 'name', 'itemInstanceId', 'effectId'], [], '$.source', errs)) {
      chkStr(ev.source.actorId, 0, 100, '$.source.actorId', errs, true); chkStr(ev.source.name, 0, 120, '$.source.name', errs);
      chkStr(ev.source.itemInstanceId, 0, 120, '$.source.itemInstanceId', errs, true); chkStr(ev.source.effectId, 0, 120, '$.source.effectId', errs, true);
    }
    chkInt(ev.occurredAtGameTimeSeconds, 0, Infinity, '$.occurredAtGameTimeSeconds', errs); chkStr(ev.turnId, 0, 100, '$.turnId', errs); chkInt(ev.round, 0, 9999, '$.round', errs);
    if ('actionRunId' in ev) chkStr(ev.actionRunId, 1, 140, '$.actionRunId', errs);
    var p = ev.payload;
    if (!isObj(p)) { pushErr(errs, '$.payload', 'nesne olmalı'); return { valid: false, errors: errs }; }
    var t = ev.eventType;
    function need(keys) { keys.forEach(function (k) { if (!(k in p)) pushErr(errs, '$.payload.' + k, 'zorunlu alan eksik'); }); }
    function optBool(k) { if (k in p && typeof p[k] !== 'boolean') pushErr(errs, '$.payload.' + k, 'boolean olmalı'); }
    if (t === 'damage' || t === 'damage_and_condition') {
      need(['amount', 'damageType']); if ('amount' in p) chkInt(p.amount, 0, Infinity, '$.payload.amount', errs); if ('damageType' in p) chkStr(p.damageType, 1, Infinity, '$.payload.damageType', errs);
      optBool('magical'); optBool('nonmagicalWeapon'); if ('sourceKind' in p && typeof p.sourceKind !== 'string') pushErr(errs, '$.payload.sourceKind', 'metin olmalı');
    }
    if (t === 'damage_and_condition') { need(['conditionId', 'duration']); if ('conditionId' in p) chkStr(p.conditionId, 1, Infinity, '$.payload.conditionId', errs); if ('duration' in p && !isObj(p.duration)) pushErr(errs, '$.payload.duration', 'nesne olmalı'); }
    if (t === 'healing' || t === 'temporary_hp') { need(['amount']); if ('amount' in p) chkInt(p.amount, 0, Infinity, '$.payload.amount', errs); }
    if (t === 'condition_add') { need(['conditionId', 'duration']); if ('conditionId' in p) chkStr(p.conditionId, 1, Infinity, '$.payload.conditionId', errs); if ('duration' in p && !isObj(p.duration)) pushErr(errs, '$.payload.duration', 'nesne olmalı'); }
    if (t === 'condition_remove') { need(['conditionId']); if ('conditionId' in p) chkStr(p.conditionId, 1, Infinity, '$.payload.conditionId', errs); }
    if (t === 'effect_applied') { need(['name', 'duration']); if ('name' in p) chkStr(p.name, 1, 120, '$.payload.name', errs); if ('duration' in p && !isObj(p.duration)) pushErr(errs, '$.payload.duration', 'nesne olmalı'); if ('effect' in p && !isObj(p.effect)) pushErr(errs, '$.payload.effect', 'nesne olmalı'); }
    if (t === 'turn_started' || t === 'turn_ended') { need(['actorId']); if ('actorId' in p) chkStr(p.actorId, 1, 100, '$.payload.actorId', errs); }
    if (t === 'saving_throw_resolved') {
      need(['ability', 'total', 'dc', 'success']);
      if ('ability' in p) chkEnum(p.ability, ABILITIES, '$.payload.ability', errs); if ('total' in p && !isInt(p.total)) pushErr(errs, '$.payload.total', 'tam sayı olmalı');
      if ('dc' in p) chkInt(p.dc, 1, 40, '$.payload.dc', errs); if ('success' in p && typeof p.success !== 'boolean') pushErr(errs, '$.payload.success', 'boolean olmalı');
      if ('conditionRecordId' in p) chkStr(p.conditionRecordId, 1, 140, '$.payload.conditionRecordId', errs);
    }
    if (t === 'effect_expired') {
      if (!('effectId' in p) && !('conditionRecordId' in p)) pushErr(errs, '$.payload', 'effectId veya conditionRecordId zorunlu');
      if ('effectId' in p) chkStr(p.effectId, 1, 140, '$.payload.effectId', errs); if ('conditionRecordId' in p) chkStr(p.conditionRecordId, 1, 140, '$.payload.conditionRecordId', errs);
    }
    return { valid: errs.length === 0, errors: errs };
  }

  // ---------------------------------------------------------------- kayıt kurucu (stat UYDURMAZ)
  function createCombatantRecord(input) {
    var i = isObj(input) ? input : {};
    var errors = [];
    if (!isActorId(i.actorId)) errors.push('actorId npc:<slug> biçiminde olmalı.');
    if (!str(i.name).trim()) errors.push('name boş olamaz.');
    if (['npc', 'monster', 'summon'].indexOf(i.entityKind) < 0) errors.push('entityKind açıkça verilmeli (npc|monster|summon).');
    if (['friendly', 'neutral', 'hostile'].indexOf(i.disposition) < 0) errors.push('disposition açıkça verilmeli; düşmanlık isim/ırktan tahmin edilmez.');
    if (typeof i.awareOfParty !== 'boolean') errors.push('awareOfParty açıkça (true/false) verilmeli.');
    var sb = isObj(i.statBlock) ? i.statBlock : {};
    if (!isInt(sb.armorClass)) errors.push('statBlock.armorClass verilmeli (uydurulmaz).');
    if (!isObj(sb.abilityScores)) errors.push('statBlock.abilityScores verilmeli (uydurulmaz).');
    var hp = isObj(sb.hitPoints) ? sb.hitPoints : {};
    if (!isInt(hp.maximum)) errors.push('statBlock.hitPoints.maximum verilmeli (uydurulmaz).');
    if (errors.length) return { ok: false, errors: errors };
    var rec = {
      schemaVersion: 1, actorId: i.actorId, name: str(i.name).trim(), entityKind: i.entityKind, disposition: i.disposition, awareOfParty: i.awareOfParty,
      statBlock: Object.assign({}, clone(sb), {
        hitPoints: { current: hp.current === undefined ? hp.maximum : hp.current, maximum: hp.maximum, temporary: hp.temporary === undefined ? 0 : hp.temporary },
        savingThrowBonuses: isObj(sb.savingThrowBonuses) ? clone(sb.savingThrowBonuses) : {},
        speed: isObj(sb.speed) ? clone(sb.speed) : {}
      }),
      defenses: Object.assign({ damageResistances: [], damageImmunities: [], damageVulnerabilities: [], conditionImmunities: [], allDamageResistance: false, nonmagicalDamageResistance: false }, clone(i.defenses || {})),
      conditions: [], activeEffects: [], resources: Array.isArray(i.resources) ? clone(i.resources) : [],
      lifecycle: Object.assign({ state: 'active', zeroHpPolicy: 'manual', removedAtGameTimeSeconds: null }, clone(i.lifecycle || {})),
      metadata: Object.assign({ loreNpcKey: null, sourceBook: null, sourcePage: null, notes: '', createdByMemberId: null, updatedByMemberId: null }, clone(i.metadata || {})),
      revision: 0
    };
    var v = validateCombatant(rec);
    return v.valid ? { ok: true, combatant: rec } : { ok: false, errors: v.errors.map(function (e) { return e.path + ': ' + e.message; }) };
  }

  // ---------------------------------------------------------------- savunmalar ve hasar (A16.15 ile aynı algoritma)
  function normList(list) { return (Array.isArray(list) ? list : []).map(resolveDamageType); }

  // Süresi dolmamış etkilerin grants alanıyla birleştirilmiş etkin savunmalar.
  function effectiveDefenses(c, now) {
    var d = c.defenses || {};
    var res = new Set(normList(d.damageResistances)), imm = new Set(normList(d.damageImmunities)), vul = new Set(normList(d.damageVulnerabilities));
    var cimm = new Set((Array.isArray(d.conditionImmunities) ? d.conditionImmunities : []).map(function (n) { var r = resolveConditionName(n); return r.conditionId === 'other' ? 'other:' + normalizeText(n) : r.conditionId; }));
    var all = d.allDamageResistance === true, nonmagical = d.nonmagicalDamageResistance === true;
    (c.activeEffects || []).forEach(function (e) {
      var dur = e.duration || {};
      if (dur.kind === 'seconds' && dur.expiresAtGameTimeSeconds !== null && now !== undefined && dur.expiresAtGameTimeSeconds <= now) return;
      var g = isObj(e.effect) && isObj(e.effect.grants) ? e.effect.grants : null; if (!g) return;
      normList(g.damageResistances).forEach(function (t) { res.add(t); });
      normList(g.damageImmunities).forEach(function (t) { imm.add(t); });
      normList(g.damageVulnerabilities).forEach(function (t) { vul.add(t); });
      (Array.isArray(g.conditionImmunities) ? g.conditionImmunities : []).forEach(function (n) { var r = resolveConditionName(n); cimm.add(r.conditionId === 'other' ? 'other:' + normalizeText(n) : r.conditionId); });
      if (g.allDamageResistance === true) all = true;
      if (g.nonmagicalDamageResistance === true) nonmagical = true;
    });
    return { resistances: Array.from(res), immunities: Array.from(imm), vulnerabilities: Array.from(vul), conditionImmunities: Array.from(cimm), allDamageResistance: all, nonmagicalDamageResistance: nonmagical };
  }

  // A16.15 characterDamageDefenses() çıktı biçimi. Oyuncuya özgü yetenekler (Ağır Zırh Ustası, Zindan Gezgini) NPC'de yoktur.
  function toReferenceDefense(def) {
    var res = def.resistances.slice(); if (def.nonmagicalDamageResistance && res.indexOf('nonmagical') < 0) res.push('nonmagical');
    return { resistances: res, immunities: def.immunities.slice(), vulnerabilities: def.vulnerabilities.slice(), allDamageResistance: !!def.allDamageResistance, heavyArmor: false, heavyArmorMaster: false, dungeonDelver: false };
  }

  // A16.15 resolveIncomingDamageEvents(character,events) gövdesinin savunma nesnesi alan karşılığı.
  function resolveIncomingDamageWithDefense(defense, events) {
    var details = [], total = 0;
    (events || []).forEach(function (event) {
      var type = String(event.type);
      var amount = Math.max(0, Math.floor(Number(event.amount) || 0));
      var immune = defense.immunities.indexOf(type) >= 0;
      var nonmagical = event.magical === false || event.nonmagical_weapon === true;
      var nonmagicalRes = nonmagical && defense.resistances.indexOf('nonmagical') >= 0;
      var typedRes = defense.resistances.indexOf(type) >= 0;
      var resisted = !immune && (defense.allDamageResistance || typedRes || nonmagicalRes || (defense.dungeonDelver && event.source_kind === 'trap'));
      var vulnerable = !immune && defense.vulnerabilities.indexOf(type) >= 0;
      var hamReduction = defense.heavyArmorMaster && event.nonmagical_weapon === true && ['bludgeoning', 'piercing', 'slashing'].indexOf(type) >= 0 ? 3 : 0;
      var afterFlat = Math.max(0, amount - hamReduction);
      var fin = immune ? 0 : (resisted && vulnerable ? afterFlat : (resisted ? Math.floor(afterFlat / 2) : (vulnerable ? afterFlat * 2 : afterFlat)));
      total += fin;
      details.push({ source: event.source || 'Hasar', type: type, amount: amount, flatReduction: hamReduction, immune: immune, resisted: resisted && !vulnerable, vulnerable: vulnerable && !resisted, resistanceAndVulnerabilityCancel: resisted && vulnerable, final: fin });
    });
    var raw = (events || []).reduce(function (n, e) { return n + Math.max(0, Math.floor(Number(e.amount) || 0)); }, 0);
    return { events: details, total: total, rawTotal: raw };
  }

  function resolveIncomingDamage(combatant, events, now) {
    return resolveIncomingDamageWithDefense(toReferenceDefense(effectiveDefenses(combatant, now)), events);
  }

  // NPC kurtarma bonusu: açık stat bloğu değeri; yoksa YALNIZCA yetenek değiştiricisi (yeterlilik UYDURULMAZ).
  function getSavingThrowBonus(c, ability) {
    var sb = c.statBlock || {};
    var explicit = isObj(sb.savingThrowBonuses) ? sb.savingThrowBonuses[ability] : undefined;
    if (isInt(explicit)) return { bonus: explicit, source: 'stat_block', assumed: false };
    var score = isObj(sb.abilityScores) ? sb.abilityScores[ability] : undefined;
    if (isInt(score)) return { bonus: abilityModifier(score), source: 'ability_modifier', assumed: true, warning: 'savingThrowBonuses.' + ability + ' yok: yalnızca yetenek değiştiricisi kullanıldı; yeterlilik varsayılmadı.' };
    return { bonus: 0, source: 'fallback_zero', assumed: true, warning: 'Yetenek puanı da yok: +0 kullanıldı.' };
  }

  // ---------------------------------------------------------------- ledger (bellek içi referans)
  // Tekrar koruma anahtarları. Normalizasyon KASITLI olarak yalnızca trim+küçük harftir; sunucu SQL'i
  // (lower(btrim(...))) ile aynı türetmeyi yapabilsin diye. Ayırt edici kısım: hasar türü / durum adı / etki adı.
  function simpleKey(x) { return String(x === undefined || x === null ? '' : x).trim().toLowerCase(); }
  function dedupeKeysForEvent(ev) {
    if (!ev || !ev.actionRunId) return [];
    var p = isObj(ev.payload) ? ev.payload : {};
    var base = ev.actionRunId + '|';
    var dmg = base + 'damage|' + ev.targetActorId + '|' + simpleKey(p.damageType);
    var cond = base + 'condition_add|' + ev.targetActorId + '|' + simpleKey(p.conditionId);
    switch (ev.eventType) {
      case 'damage': return [dmg];
      case 'condition_add': return [cond];
      case 'damage_and_condition': return [dmg, cond];
      case 'condition_remove': return [base + 'condition_remove|' + ev.targetActorId + '|' + simpleKey(p.conditionId)];
      case 'healing': case 'temporary_hp': return [base + ev.eventType + '|' + ev.targetActorId + '|'];
      case 'effect_applied': return [base + 'effect_applied|' + ev.targetActorId + '|' + simpleKey(p.name)];
      default: return [];
    }
  }
  function createMemoryLedger(initial) {
    var byId = new Map(), keys = new Map();
    var api = {
      has: function (id) { return byId.has(id); },
      get: function (id) { return byId.get(id); },
      hasDedupeKey: function (k) { return keys.has(k); },
      getByDedupeKey: function (k) { return keys.get(k) && byId.get(keys.get(k)); },
      record: function (entry) { byId.set(entry.eventId, clone(entry)); (entry.dedupeKeys || []).forEach(function (k) { keys.set(k, entry.eventId); }); return api; },
      entries: function () { return Array.from(byId.values()).map(clone); },
      size: function () { return byId.size; }
    };
    (initial || []).forEach(api.record);
    return api;
  }
  function makeEventId(parts) {
    if (!Array.isArray(parts) || !parts.length) throw new Error('makeEventId: parça listesi gerekli.');
    var s = parts.map(function (p) { var t = str(p).trim(); if (!t) throw new Error('makeEventId: boş parça olamaz (kararlı kimlik gerekir; cihaz saatiyle yedek kimlik üretilmez).'); return t.replace(/\s+/g, '_'); }).join(':');
    if (s.length > 140) throw new Error('makeEventId: kimlik 140 karakteri aşıyor.');
    if (s.length < 8) throw new Error('makeEventId: kimlik en az 8 karakter olmalı.');
    return s;
  }

  // ---------------------------------------------------------------- olay uygulama çekirdeği
  function newRun(combatant, event, ctx) {
    return { c: clone(combatant), ev: event, ctx: ctx || {}, now: event.occurredAtGameTimeSeconds, round: event.round, notices: [], emitted: [], pendingSaves: [], blocked: [], assumptions: [], changed: false, details: {}, reject: null };
  }
  function sourceFromEvent(ev, extraEffectId) {
    var s = ev.source || {};
    return { actorId: s.actorId === undefined ? null : s.actorId, name: str(s.name).slice(0, 120), itemInstanceId: s.itemInstanceId === undefined ? null : s.itemInstanceId, effectId: extraEffectId !== undefined ? extraEffectId : (s.effectId === undefined ? null : s.effectId), eventId: ev.eventId };
  }
  function label(id, displayName) { return displayName || CONDITION_LABELS_TR[id] || id; }

  function isImmuneToCondition(run, conditionId, displayName) {
    var def = effectiveDefenses(run.c, run.now);
    var key = conditionId === 'other' ? 'other:' + normalizeText(displayName) : conditionId;
    return def.conditionImmunities.indexOf(key) >= 0;
  }

  function removeConditionsByPredicate(run, pred, reason) {
    var kept = [], removed = [];
    run.c.conditions.forEach(function (c) { (pred(c) ? removed : kept).push(c); });
    if (removed.length) {
      run.c.conditions = kept; run.changed = true;
      removed.forEach(function (c) { run.emitted.push({ type: 'condition_removed', actorId: run.c.actorId, conditionId: c.conditionId, recordId: c.id, reason: reason }); run.notices.push(run.c.name + ': ' + label(c.conditionId, c.displayName) + ' durumu sona erdi/kaldırıldı.'); });
    }
    return removed.length;
  }

  // Tek bir durumu ekler (bağışıklık, kapasite, süre kontrolü dahil). true: eklendi.
  function addCondition(run, spec) {
    var rc = resolveConditionName(spec.name);
    var disp = spec.displayName || rc.displayName;
    if (isImmuneToCondition(run, rc.conditionId, spec.name)) {
      run.blocked.push({ kind: 'condition_immunity', conditionId: rc.conditionId, displayName: disp });
      run.notices.push(run.c.name + ': ' + disp + ' durumuna bağışık; durum uygulanmadı.');
      return false;
    }
    if (run.c.conditions.length >= LIMITS.conditions) { run.reject = { code: 'LIMIT_EXCEEDED', message: 'Bir savaşçı en çok ' + LIMITS.conditions + ' durum taşıyabilir.' }; return false; }
    var d = completeDuration(spec.duration, run.now, run.round, run.ctx.combat);
    if (d.error) { run.reject = { code: 'DURATION_INVALID', message: d.error }; return false; }
    if (d.assumption) run.assumptions.push(d.assumption);
    var save = null;
    if (spec.saveToEnd) {
      var s = spec.saveToEnd;
      if (ABILITIES.indexOf(s.ability) < 0 || !intIn(s.dc, 1, 40) || ['turn_start', 'turn_end', 'round_end', 'event'].indexOf(s.timing) < 0) { run.reject = { code: 'SAVE_RULE_INVALID', message: 'saveToEnd kuralı geçersiz (ability/dc/timing).' }; return false; }
      save = { ability: s.ability, dc: s.dc, timing: s.timing, repeat: s.repeat !== false, endsOnSuccess: s.endsOnSuccess !== false };
    }
    var idSuffix = rc.conditionId === 'other' ? 'other-' + slug(spec.name) : rc.conditionId;
    var rec = { id: 'cond:' + run.ev.eventId + ':' + idSuffix + (spec.index ? ':' + spec.index : ''), conditionId: rc.conditionId, displayName: disp, source: sourceFromEvent(run.ev, spec.effectId), appliedAtGameTimeSeconds: run.now, appliedAtRound: run.round, duration: d.duration, saveToEnd: save };
    run.c.conditions.push(rec); run.changed = true;
    run.emitted.push({ type: 'condition_added', actorId: run.c.actorId, conditionId: rc.conditionId, displayName: disp, recordId: rec.id });
    run.notices.push(run.c.name + ': ' + disp + ' durumu uygulandı.');
    return true;
  }

  function applyZeroHp(run) {
    var pol = run.c.lifecycle.zeroHpPolicy;
    run.emitted.push({ type: 'zero_hp_reached', actorId: run.c.actorId, policy: pol });
    if (pol === 'manual') { run.notices.push(run.c.name + ': Can 0\'a düştü; sıfır Can politikası "manual" olduğundan sonuç GM kararına bırakıldı.'); run.emitted[run.emitted.length - 1].needsGmDecision = true; return; }
    var prev = run.c.lifecycle.state;
    if (pol === 'dead') run.c.lifecycle.state = 'dead';
    else if (pol === 'defeated') run.c.lifecycle.state = 'defeated';
    else { // unconscious | death_saves
      run.c.lifecycle.state = 'unconscious';
      if (!run.c.conditions.some(function (c) { return c.conditionId === 'unconscious' && c.source.effectId === 'zero-hp-policy'; })) {
        var rc = { conditionId: 'unconscious' };
        if (!isImmuneToCondition(run, 'unconscious', 'Bilinçsiz') && run.c.conditions.length < LIMITS.conditions) {
          run.c.conditions.push({ id: 'cond:' + run.ev.eventId + ':zero-hp', conditionId: rc.conditionId, displayName: 'Bilinçsiz', source: sourceFromEvent(run.ev, 'zero-hp-policy'), appliedAtGameTimeSeconds: run.now, appliedAtRound: run.round, duration: { kind: 'manual', amount: null, unit: null, endEvent: null, endActorId: null, endTiming: null, expiresAtGameTimeSeconds: null, expiresAtRound: null }, saveToEnd: null });
        }
      }
      if (pol === 'death_saves') run.notices.push(run.c.name + ': Ölüm kurtarmaları bu motorda yönetilmez; GM tarafından işlenmeli.');
    }
    if (prev !== run.c.lifecycle.state) run.emitted.push({ type: 'lifecycle_changed', actorId: run.c.actorId, from: prev, to: run.c.lifecycle.state });
    if (run.c.lifecycle.state === 'dead') run.emitted.push({ type: 'combatant_died', actorId: run.c.actorId });
    run.notices.push(run.c.name + ': Can 0 — durum "' + run.c.lifecycle.state + '" (politika: ' + pol + ').');
  }

  function damagePart(run, p, forceSourceName) {
    var hpObj = run.c.statBlock.hitPoints;
    var before = { hp: hpObj.current, temp: hpObj.temporary };
    var type = resolveDamageType(p.damageType);
    var srcName = forceSourceName || str(run.ev.source && run.ev.source.name) || 'Hasar';
    var resolution = resolveIncomingDamage(run.c, [{ source: srcName, type: type, amount: p.amount, magical: p.magical !== false, nonmagical_weapon: p.nonmagicalWeapon === true, source_kind: p.sourceKind || 'other' }], run.now);
    var amount = resolution.total;
    if (run.c.lifecycle.state === 'dead') { run.details.damage = { resolution: resolution, absorbed: 0, hpLost: 0, skipped: 'dead' }; run.notices.push(run.c.name + ': Hedef zaten ölü; hasar uygulanmadı.'); return; }
    var absorbed = Math.min(hpObj.temporary, amount);
    hpObj.temporary -= absorbed; amount -= absorbed;
    hpObj.current = clampNum(hpObj.current - amount, 0, hpObj.maximum);
    var changed = hpObj.current !== before.hp || hpObj.temporary !== before.temp;
    if (changed) run.changed = true;
    run.details.damage = { resolution: resolution, absorbed: absorbed, hpLost: before.hp - hpObj.current, tempBefore: before.temp, hpBefore: before.hp };
    if (resolution.total > 0) run.notices.push(run.c.name + ' ' + (absorbed ? 'Geçici Can ile ' + absorbed + ' ' : '') + amount + ' Can kaybetti.');
    else if (resolution.rawTotal > 0) run.notices.push(run.c.name + ': ' + type + ' hasarı bağışıklık/direnç nedeniyle 0\'a indi.');
    // Geçici Can hasarı tamamen karşılarsa Can'a hasar olayı ÜRETİLMEZ (kabul #22); yalnızca emilim bildirimi gider.
    // (A16.15 oyuncu akışı temp emilimde de damage_taken gönderir; savaşçıların envanter tetikleyicisi olmadığı için fark yoktur.)
    var hpLost = before.hp - hpObj.current;
    if (hpLost > 0) run.emitted.push({ type: 'damage_taken', actorId: run.c.actorId, amount: hpLost + absorbed, hpLost: hpLost, tempAbsorbed: absorbed, damageType: type });
    else if (absorbed > 0) run.emitted.push({ type: 'temporary_hp_absorbed', actorId: run.c.actorId, amount: absorbed, damageType: type });
    if (before.hp > 0 && hpObj.current === 0) applyZeroHp(run);
  }

  function healingPart(run, amount) {
    var hpObj = run.c.statBlock.hitPoints;
    if (run.c.lifecycle.state === 'dead') { run.notices.push(run.c.name + ': Ölü hedef sıradan iyileştirmeyle iyileşmez; GM kaydı elle düzeltmeli.'); run.details.healing = { healed: 0, skipped: 'dead' }; return; }
    var before = hpObj.current;
    hpObj.current = clampNum(hpObj.current + Math.max(0, amount), 0, hpObj.maximum);
    var healed = hpObj.current - before;
    run.details.healing = { healed: healed };
    if (healed > 0) {
      run.changed = true; run.notices.push(run.c.name + ': ' + healed + ' Can iyileşti.');
      if (before === 0 && (run.c.lifecycle.state === 'unconscious' || run.c.lifecycle.state === 'defeated')) {
        var prev = run.c.lifecycle.state; run.c.lifecycle.state = 'active';
        removeConditionsByPredicate(run, function (c) { return c.source.effectId === 'zero-hp-policy'; }, 'healed');
        run.emitted.push({ type: 'lifecycle_changed', actorId: run.c.actorId, from: prev, to: 'active' });
      }
    }
  }

  function expireEffectRecord(run, eff, reason) {
    run.c.activeEffects = run.c.activeEffects.filter(function (e) { return e.id !== eff.id; });
    run.changed = true;
    removeConditionsByPredicate(run, function (c) { return c.source.effectId === eff.id; }, 'effect_expired');
    run.emitted.push({ type: 'effect_expired', actorId: run.c.actorId, effectId: eff.id, name: eff.name, reason: reason });
    run.notices.push(run.c.name + ': ' + eff.name + ' etkisi sona erdi.');
    var onExpire = isObj(eff.effect) && Array.isArray(eff.effect.conditionsOnExpire) ? eff.effect.conditionsOnExpire : [];
    onExpire.forEach(function (name, i) { addCondition(run, { name: name, duration: { kind: 'seconds', amount: SECONDS_PER_ROUND }, effectId: null, index: 'x' + (i + 1) }); });
  }
  function expireConditionRecord(run, rec, reason) {
    removeConditionsByPredicate(run, function (c) { return c.id === rec.id; }, reason);
  }

  // Süresi dolanları (oyun saati / round / olay) tek geçişte temizler.
  function sweepExpired(run) {
    var ev = run.ev, now = run.now;
    run.c.conditions.slice().forEach(function (c) { if (durationEndsOn(c, c, ev, now)) expireConditionRecord(run, c, 'duration_ended'); });
    run.c.activeEffects.slice().forEach(function (e) {
      // Etkilerde uygulama round'u süre içindeki expiresAtRound olarak saklıdır (completeDuration hesaplar).
      if (durationEndsOn({ duration: e.duration, appliedAtRound: null }, {}, ev, now)) expireEffectRecord(run, e, 'duration_ended');
    });
  }

  function collectPendingSaves(run, timing) {
    run.c.conditions.forEach(function (c) {
      if (c.saveToEnd && c.saveToEnd.timing === timing) {
        var b = getSavingThrowBonus(run.c, c.saveToEnd.ability);
        run.pendingSaves.push({ conditionRecordId: c.id, conditionId: c.conditionId, ability: c.saveToEnd.ability, dc: c.saveToEnd.dc, bonus: b.bonus, bonusSource: b.source, warning: b.warning || null, repeat: c.saveToEnd.repeat, endsOnSuccess: c.saveToEnd.endsOnSuccess });
      }
    });
  }
  function resetResources(run, reset) {
    run.c.resources.forEach(function (r) { if (r.reset === reset && r.current !== r.maximum) { r.current = r.maximum; run.changed = true; run.notices.push(run.c.name + ': ' + r.label + ' yenilendi.'); } });
  }

  function reject(run, code, message) { return { code: code, message: message }; }

  function handlers(run) {
    var ev = run.ev, p = ev.payload;
    switch (ev.eventType) {
      case 'damage': damagePart(run, p); return;
      case 'damage_and_condition':
        damagePart(run, p);
        if (!run.reject) addCondition(run, { name: p.conditionId, displayName: p.displayName, duration: p.duration, saveToEnd: p.saveToEnd });
        return;
      case 'healing': healingPart(run, p.amount); return;
      case 'temporary_hp': {
        var h = run.c.statBlock.hitPoints, b = h.temporary; h.temporary = Math.max(h.temporary, p.amount);
        if (h.temporary !== b) { run.changed = true; run.notices.push(run.c.name + ': ' + h.temporary + ' Geçici Can.'); }
        run.details.temporaryHp = { before: b, after: h.temporary }; return;
      }
      case 'condition_add': addCondition(run, { name: p.conditionId, displayName: p.displayName, duration: p.duration, saveToEnd: p.saveToEnd }); return;
      case 'condition_remove': {
        var rc = resolveConditionName(p.conditionId);
        var n = removeConditionsByPredicate(run, function (c) {
          if (p.recordId) return c.id === p.recordId;
          return rc.conditionId === 'other' ? (c.conditionId === 'other' && normalizeText(c.displayName) === normalizeText(p.conditionId)) : c.conditionId === rc.conditionId;
        }, 'removed');
        if (!n) run.notices.push(run.c.name + ': Kaldırılacak ' + rc.displayName + ' durumu bulunamadı.');
        return;
      }
      case 'effect_applied': {
        if (run.c.activeEffects.length >= LIMITS.activeEffects) { run.reject = { code: 'LIMIT_EXCEEDED', message: 'Bir savaşçı en çok ' + LIMITS.activeEffects + ' etkin etki taşıyabilir.' }; return; }
        var d = completeDuration(p.duration, run.now, run.round, run.ctx.combat);
        if (d.error) { run.reject = { code: 'DURATION_INVALID', message: d.error }; return; }
        if (d.assumption) run.assumptions.push(d.assumption);
        var effId = 'eff:' + ev.eventId;
        var effect = isObj(p.effect) ? clone(p.effect) : {};
        var rec = { id: effId, name: str(p.name).slice(0, 120), source: sourceFromEvent(ev), startedAtGameTimeSeconds: run.now, duration: d.duration, effect: effect, eventState: { processedEventIds: [], triggeredTurnKeys: {} } };
        // Etkinin uygulandığı round'u süre kaydıyla birlikte tut (expiresAtRound zaten hesaplı).
        run.c.activeEffects.push(rec); run.changed = true;
        run.emitted.push({ type: 'effect_applied', actorId: run.c.actorId, effectId: effId, name: rec.name });
        run.notices.push(run.c.name + ': ' + rec.name + ' etkisi uygulandı.');
        var known = ['grants', 'conditionsAdd', 'conditionsOnExpire'];
        var unknown = Object.keys(effect).filter(function (k) { return known.indexOf(k) < 0; });
        if (unknown.length) run.notices.push(rec.name + ': motorun yorumlamadığı etki anahtarları yalnızca saklandı: ' + unknown.join(', ') + '.');
        (Array.isArray(effect.conditionsAdd) ? effect.conditionsAdd : []).forEach(function (name, i) { addCondition(run, { name: name, duration: d.duration, effectId: effId, index: 'e' + (i + 1) }); });
        return;
      }
      case 'saving_throw_resolved': {
        if (p.success !== (p.total >= p.dc)) { run.reject = { code: 'SAVE_INCONSISTENT', message: 'success değeri total >= dc ile tutarlı değil.' }; return; }
        if (!p.conditionRecordId) { run.notices.push(run.c.name + ': Kurtarma sonucu kaydedildi (bağlı durum belirtilmedi).'); return; }
        var rec2 = run.c.conditions.filter(function (c) { return c.id === p.conditionRecordId; })[0];
        if (!rec2) { run.reject = { code: 'RECORD_NOT_FOUND', message: 'Bağlı durum kaydı bulunamadı: ' + p.conditionRecordId }; return; }
        if (!rec2.saveToEnd) { run.reject = { code: 'SAVE_MISMATCH', message: 'Bu durumun kurtarmayla bitme kuralı yok.' }; return; }
        if (rec2.saveToEnd.ability !== p.ability || rec2.saveToEnd.dc !== p.dc) { run.reject = { code: 'SAVE_MISMATCH', message: 'Kurtarma yeteneği/DC, durum kuralıyla uyuşmuyor.' }; return; }
        if (p.success && rec2.saveToEnd.endsOnSuccess) { expireConditionRecord(run, rec2, 'save_succeeded'); }
        else if (!p.success && rec2.saveToEnd.repeat === false) { rec2.saveToEnd = null; run.changed = true; run.notices.push(run.c.name + ': ' + label(rec2.conditionId, rec2.displayName) + ' için tek kurtarma hakkı kullanıldı; tekrar yok.'); }
        else run.notices.push(run.c.name + ': ' + label(rec2.conditionId, rec2.displayName) + ' kurtarması ' + (p.success ? 'başarılı ama durumu bitirmiyor.' : 'başarısız; durum sürüyor.'));
        return;
      }
      case 'turn_started':
        if (p.actorId === run.c.actorId) { resetResources(run, 'turn_start'); collectPendingSaves(run, 'turn_start'); }
        return; // sona erme taraması sweepExpired içinde yapıldı
      case 'turn_ended':
        if (p.actorId === run.c.actorId) collectPendingSaves(run, 'turn_end');
        return;
      case 'round_started':
        resetResources(run, 'round_start'); collectPendingSaves(run, 'round_end'); return;
      case 'time_advanced': return;
      case 'effect_expired': {
        var found = false;
        if (p.effectId) { var e = run.c.activeEffects.filter(function (x) { return x.id === p.effectId; })[0]; if (e) { found = true; expireEffectRecord(run, e, 'external'); } }
        if (p.conditionRecordId) { var c2 = run.c.conditions.filter(function (x) { return x.id === p.conditionRecordId; })[0]; if (c2) { found = true; expireConditionRecord(run, c2, 'external'); } }
        if (!found) run.notices.push(run.c.name + ': Sona erdirilecek kayıt bulunamadı (zaten bitmiş olabilir).');
        return;
      }
      case 'combat_ended': {
        run.c.conditions.slice().concat(run.c.activeEffects.slice()).forEach(function (r) {
          var d = r.duration; if (!d || d.kind !== 'rounds') return;
          var applied = r.appliedAtRound !== undefined ? r.appliedAtRound : null;
          var thr = d.expiresAtRound !== null && d.expiresAtRound !== undefined ? d.expiresAtRound : (applied === null ? null : applied + d.amount);
          var remaining = thr === null ? d.amount : Math.max(0, thr - run.round);
          if (remaining === 0) { if (r.conditionId !== undefined) expireConditionRecord(run, r, 'combat_ended'); else expireEffectRecord(run, r, 'combat_ended'); return; }
          r.duration = { kind: 'seconds', amount: remaining * SECONDS_PER_ROUND, unit: 'seconds', endEvent: null, endActorId: null, endTiming: null, expiresAtGameTimeSeconds: run.now + remaining * SECONDS_PER_ROUND, expiresAtRound: null };
          run.changed = true; run.notices.push(run.c.name + ': ' + (r.name || label(r.conditionId, r.displayName)) + ' round süresi oyun saatine çevrildi (' + remaining + ' round × ' + SECONDS_PER_ROUND + ' sn).');
        });
        return;
      }
      default: run.reject = { code: 'UNSUPPORTED_EVENT', message: 'Desteklenmeyen olay türü: ' + ev.eventType };
    }
  }

  function applyEvent(combatant, event, context) {
    var ctx = context || {};
    function out(status, code, message, extra) { return Object.assign({ ok: status !== 'rejected', status: status, code: code || null, message: message || null, combatant: clone(combatant), changed: false, notices: [], emittedEvents: [], pendingSaves: [], blocked: [], assumptions: [], details: {}, ledgerEntry: null, event: clone(event) }, extra || {}); }
    if (!isObj(combatant)) return out('rejected', 'COMBATANT_REQUIRED', 'Savaşçı kaydı gerekli.');
    if (!isObj(event)) return out('rejected', 'EVENT_INVALID', 'Olay nesnesi gerekli.');
    if (typeof event.eventId !== 'string' || !event.eventId.trim()) return out('rejected', 'EVENT_ID_REQUIRED', 'Her mekanik değişiklik için uygulama tarafından üretilmiş kararlı eventId zorunludur.');
    var vc = validateCombatant(combatant);
    if (!vc.valid) return out('rejected', 'COMBATANT_INVALID', 'Savaşçı kaydı geçersiz: ' + vc.errors.slice(0, 3).map(function (e) { return e.path + ' ' + e.message; }).join('; '), { errors: vc.errors });
    var ve = validateEvent(event);
    if (!ve.valid) return out('rejected', 'EVENT_INVALID', 'Olay geçersiz: ' + ve.errors.slice(0, 3).map(function (e) { return e.path + ' ' + e.message; }).join('; '), { errors: ve.errors });
    if (event.targetActorId !== combatant.actorId) return out('rejected', 'TARGET_MISMATCH', 'Olayın hedefi (' + event.targetActorId + ') bu savaşçıyla (' + combatant.actorId + ') eşleşmiyor.');
    var ledger = ctx.ledger;
    if (ledger) {
      if (ledger.has(event.eventId)) { var prev = ledger.get(event.eventId); return out('already_applied', 'ALREADY_APPLIED', 'Bu eventId daha önce uygulandı; Can/durum yeniden değiştirilmedi.', { previous: clone(prev), notices: prev && prev.result && Array.isArray(prev.result.notices) ? prev.result.notices.slice() : [] }); }
      var keys = dedupeKeysForEvent(event);
      for (var i = 0; i < keys.length; i++) if (ledger.hasDedupeKey(keys[i])) return out('already_applied', 'ALREADY_APPLIED_ACTION', 'Aynı eylem çalıştırması (actionRunId) için bu etki zaten uygulandı.', { previous: clone(ledger.getByDedupeKey(keys[i]) || null), duplicateOf: 'actionRun' });
    }
    if (combatant.lifecycle.state === 'removed') return out('rejected', 'TARGET_REMOVED', 'Savaştan çıkarılmış savaşçıya olay uygulanamaz.');

    var run = newRun(combatant, event, ctx);
    sweepExpired(run);
    handlers(run);
    if (run.reject) return out('rejected', run.reject.code, run.reject.message);
    var vr = validateCombatant(run.c);
    if (!vr.valid) return out('rejected', 'RESULT_INVALID', 'Motor geçersiz bir sonuç üretti; hiçbir değişiklik uygulanmadı: ' + vr.errors.slice(0, 2).map(function (e) { return e.path + ' ' + e.message; }).join('; '), { errors: vr.errors });
    var status = run.changed ? 'applied' : 'no_change';
    var result = { status: status, changed: run.changed, notices: run.notices.slice(), emittedEvents: clone(run.emitted), pendingSaves: clone(run.pendingSaves), blocked: clone(run.blocked), assumptions: run.assumptions.slice(), details: clone(run.details) };
    return out(status, null, null, {
      combatant: run.c, changed: run.changed, notices: run.notices, emittedEvents: run.emitted, pendingSaves: run.pendingSaves, blocked: run.blocked, assumptions: run.assumptions, details: run.details,
      ledgerEntry: { eventId: event.eventId, eventType: event.eventType, targetActorId: event.targetActorId, dedupeKeys: dedupeKeysForEvent(event), appliedAtGameTimeSeconds: event.occurredAtGameTimeSeconds, result: result }
    });
  }

  // ---------------------------------------------------------------- eşya sonucu → olay → uygulama
  var OUTCOME_TO_EVENT = { damage: 'damage', damage_and_condition: 'damage_and_condition', healing: 'healing', temporary_hp: 'temporary_hp', condition_add: 'condition_add', condition_remove: 'condition_remove', apply_effect: 'effect_applied', effect_applied: 'effect_applied' };

  function buildEventFromOutcome(combatant, outcome, context) {
    var ctx = context || {};
    if (!isObj(outcome)) return { error: { code: 'OUTCOME_INVALID', message: 'Sonuç nesnesi gerekli.' } };
    var eventType = OUTCOME_TO_EVENT[outcome.kind];
    if (!eventType) return { error: { code: 'OUTCOME_UNSUPPORTED', message: 'Desteklenmeyen sonuç türü: ' + str(outcome.kind) } };
    if (outcome.targetScope === 'self') return { error: { code: 'SCOPE_INVALID', message: 'targetScope "self" oyuncu karakteri içindir; savaşçı hedefine uygulanmaz.' } };
    var payload = {};
    var amount = Math.max(0, Math.floor(Number(outcome.amount) || 0));
    if (eventType === 'damage' || eventType === 'damage_and_condition') { payload.amount = amount; payload.damageType = str(outcome.damageType || 'force'); payload.magical = outcome.magical !== false; payload.sourceKind = 'item'; }
    if (eventType === 'healing' || eventType === 'temporary_hp') payload.amount = amount;
    if (eventType === 'damage_and_condition' || eventType === 'condition_add') { payload.conditionId = str(outcome.condition); payload.duration = buildDurationFromOutcome(outcome); if (isObj(outcome.saveToEnd)) payload.saveToEnd = clone(outcome.saveToEnd); }
    if (eventType === 'condition_remove') payload.conditionId = str(outcome.condition);
    if (eventType === 'effect_applied') { payload.name = str(outcome.name || outcome.source || 'Etki'); payload.duration = buildDurationFromOutcome(outcome); payload.effect = isObj(outcome.effects) ? clone(outcome.effects) : (isObj(outcome.effect) ? clone(outcome.effect) : {}); }
    var s = ctx.source || {};
    var ev = {
      schemaVersion: 1, eventId: ctx.eventId, eventType: eventType, roomCode: str(ctx.roomCode || 'local'), targetActorId: combatant && combatant.actorId,
      source: { actorId: outcome.sourceActorId !== undefined ? outcome.sourceActorId : (s.actorId === undefined ? null : s.actorId), name: str(outcome.source || s.name || 'Eşya etkisi').slice(0, 120), itemInstanceId: s.itemInstanceId === undefined ? null : s.itemInstanceId, effectId: s.effectId === undefined ? null : s.effectId },
      occurredAtGameTimeSeconds: toInt(ctx.gameTimeSeconds, 0), turnId: str(ctx.turnId || ''), round: toInt(ctx.round, 0), payload: payload
    };
    if (ctx.actionRunId) ev.actionRunId = String(ctx.actionRunId);
    return { event: ev };
  }

  // A16.15 resolveInventoryStructuredAction() sonucunu dış hedefe uygular.
  function applyOutcomeToCombatant(combatant, outcome, context) {
    var ctx = context || {};
    if (!ctx.eventId || typeof ctx.eventId !== 'string' || !ctx.eventId.trim()) return { ok: false, status: 'rejected', code: 'EVENT_ID_REQUIRED', message: 'Her mekanik değişiklik için uygulama tarafından üretilmiş kararlı eventId zorunludur.', combatant: clone(combatant), changed: false, notices: [], emittedEvents: [], pendingSaves: [], blocked: [], assumptions: [], details: {}, ledgerEntry: null, event: null };
    var built = buildEventFromOutcome(combatant, outcome, ctx);
    if (built.error) return { ok: false, status: 'rejected', code: built.error.code, message: built.error.message, combatant: clone(combatant), changed: false, notices: [], emittedEvents: [], pendingSaves: [], blocked: [], assumptions: [], details: {}, ledgerEntry: null, event: null };
    return applyEvent(combatant, built.event, ctx);
  }

  return {
    VERSION: VERSION, SCHEMA_VERSION: SCHEMA_VERSION, SECONDS_PER_ROUND: SECONDS_PER_ROUND, LIMITS: LIMITS,
    ABILITIES: ABILITIES, CONDITION_IDS: CONDITION_IDS, EVENT_TYPES: EVENT_TYPES, ACTOR_ID_PATTERN: ACTOR_ID_RE.source,
    normalizeText: normalizeText, resolveConditionName: resolveConditionName, resolveDamageType: resolveDamageType, abilityModifier: abilityModifier, isActorId: isActorId,
    parseDurationText: parseDurationText, buildDurationFromOutcome: buildDurationFromOutcome, completeDuration: completeDuration,
    validateCombatant: validateCombatant, validateEvent: validateEvent, createCombatantRecord: createCombatantRecord,
    effectiveDefenses: effectiveDefenses, toReferenceDefense: toReferenceDefense, resolveIncomingDamage: resolveIncomingDamage, resolveIncomingDamageWithDefense: resolveIncomingDamageWithDefense,
    getSavingThrowBonus: getSavingThrowBonus,
    createMemoryLedger: createMemoryLedger, makeEventId: makeEventId, dedupeKeysForEvent: dedupeKeysForEvent,
    buildEventFromOutcome: buildEventFromOutcome, applyEvent: applyEvent, applyOutcomeToCombatant: applyOutcomeToCombatant
  };
});
