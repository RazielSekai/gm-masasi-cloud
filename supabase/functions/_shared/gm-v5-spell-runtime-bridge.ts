import "./gm-v5-spell-engine.v1.js";
import "./gm-v5-spell-resolver.v1.js";
import "./gm-v5-spell-catalog-adapter.v1.js";

type AnyRecord = Record<string, unknown>;
type EngineApi = { prepareCast(input: AnyRecord): AnyRecord };
type ResolverApi = {
  resolve(input: AnyRecord): AnyRecord;
  damageExpression(effect: AnyRecord, spell: AnyRecord, slotLevel: number, casterLevel: number): string | null;
  criticalDice(expression: string): string | null;
};
type CatalogApi = { adaptCatalogRow(row: AnyRecord, overlay?: unknown): AnyRecord };
type RuntimeGlobals = {
  GMSpellEngineV1?: EngineApi;
  GMSpellResolverV1?: ResolverApi;
  GMSpellCatalogAdapterV1?: CatalogApi;
};


function canonicalSavingAbility(value: unknown): string | null {
  const aliases: Record<string, string> = {
    str: "strength", strength: "strength",
    dex: "dexterity", dexterity: "dexterity",
    con: "constitution", constitution: "constitution",
    int: "intelligence", intelligence: "intelligence",
    wis: "wisdom", wisdom: "wisdom",
    cha: "charisma", charisma: "charisma",
  };
  return typeof value === "string" ? aliases[value.trim().toLowerCase()] ?? null : null;
}

function asRecordArray(value: unknown): AnyRecord[] {
  return Array.isArray(value) ? value.filter(isRecord) : [];
}
function bindingForSave(request: SpellPreflightRequest, payload: AnyRecord, revisions: AnyRecord): AnyRecord {
  return {
    operation_id: request.operation_id,
    request_digest: request.request_digest,
    room_code: request.room_id,
    member_id: String(payload.caster_member_id),
    caster_id: String(payload.caster_member_id),
    spell_id: String(payload.spell_id),
    snapshot_revisions: revisions,
  };
}


function isRecord(value: unknown): value is AnyRecord {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}
function sameNumber(a: unknown, b: unknown): boolean {
  return typeof a === "number" && Number.isSafeInteger(a) &&
    typeof b === "number" && Number.isSafeInteger(b) && a === b;
}
function sameDice(left: unknown, right: unknown): boolean {
  return Array.isArray(left) && Array.isArray(right) &&
    JSON.stringify(left) === JSON.stringify(right) &&
    left.every((die) => typeof die === "number" && Number.isInteger(die) && die >= 1 && die <= 1000);
}
function validReceiptOperationBinding(row: AnyRecord, operationId: string, requestDigest: string): boolean {
  if (row.operation_id === null && row.request_digest === null && row.applied_at === null) return true;
  return row.operation_id === operationId && row.request_digest === requestDigest &&
    typeof row.applied_at === "string" && row.applied_at.length > 0;
}
function fail(code: string, message: string, status = 400): AnyRecord {
  return { ok: false, status, code, message };
}
function jsonResponse(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

export type SpellPreflightRequest = {
  room_id: string;
  world_id: string;
  campaign_id: string;
  operation_id: string;
  request_digest: string;
  payload: AnyRecord;
};

export async function preflightSpellCast(
  fetchImpl: typeof fetch,
  supabaseUrl: string,
  serviceKey: string,
  request: SpellPreflightRequest,
): Promise<AnyRecord> {
  const payload = request.payload;
  const receiptId = payload.s02_receipt_id;
  if (typeof receiptId !== "string") return fail("SPELL_ENGINE_S02_RECEIPT_REQUIRED", "Spell Engine preflight yalnız S-02 makbuzlu saldırı büyülerinde çalışır.");
  const contextArgs = {
    p_room_id: request.room_id,
    p_world_id: request.world_id,
    p_campaign_id: request.campaign_id,
    p_encounter_id: payload.encounter_id,
    p_expected_revision: payload.expected_revision,
    p_expected_character_revision: payload.expected_character_revision,
    p_expected_turn_revision: payload.expected_turn_revision,
    p_caster_member_id: payload.caster_member_id,
    p_spell_id: payload.spell_id,
    p_slot_level: payload.slot_level,
    p_s02_receipt_id: receiptId,
    p_operation_id: request.operation_id,
    p_request_digest: request.request_digest,
  };

  let contextResponse: Response;
  try {
    contextResponse = await fetchImpl(
      supabaseUrl.replace(/\/+$/, "") + "/rest/v1/rpc/gm_v5_get_spell_engine_context_v3",
      {
        method: "POST",
        headers: {
          apikey: serviceKey,
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify(contextArgs),
        cache: "no-store",
      },
    );
  } catch {
    return fail("SPELL_ENGINE_CONTEXT_UNAVAILABLE", "Büyü için yetkili savaş bağlamına ulaşılamadı.", 503);
  }
  if (!contextResponse.ok) {
    const detail = await contextResponse.text().catch(() => "");
    const safeCode = detail.match(/SPELL_ENGINE_[A-Z0-9_]+/)?.[0] ?? "SPELL_ENGINE_CONTEXT_REJECTED";
    return fail(safeCode, "S-02 makbuzu veya canlı savaş bağlamı doğrulanamadı.");
  }
  const contextValue = await contextResponse.json().catch(() => null);
  if (!isRecord(contextValue)) return fail("SPELL_ENGINE_CONTEXT_RESPONSE_INVALID", "Yetkili büyü bağlamı geçerli bir nesne değil.", 502);

  if (contextValue.status === "duplicate") {
    return {
      ok: true,
      summary: {
        status: "duplicate",
        operation_id: request.operation_id,
        s02_receipt_id: receiptId,
        engine_version: "1.2.0",
        resolver_version: "v1",
      },
    };
  }
  if (contextValue.status !== "ready") return fail("SPELL_ENGINE_CONTEXT_NOT_READY", "Yetkili büyü bağlamı kullanıma hazır değil.", 409);

  const globals = globalThis as unknown as RuntimeGlobals;
  const engine = globals.GMSpellEngineV1;
  const resolver = globals.GMSpellResolverV1;
  const catalog = globals.GMSpellCatalogAdapterV1;
  if (!engine || !resolver || !catalog) {
    return fail("SPELL_ENGINE_BUNDLE_MISSING", "Spell Engine/Resolver/kanonik katalog adapter paketi yüklenemedi.", 500);
  }

  const adapted = catalog.adaptCatalogRow(contextValue.catalog_row as AnyRecord, null);
  if (!isRecord(adapted) || adapted.ok !== true || !isRecord(adapted.spell)) {
    return fail(
      typeof adapted?.code === "string" ? adapted.code : "SPELL_ENGINE_CATALOG_ADAPTER_REJECTED",
      typeof adapted?.message === "string" ? adapted.message : "Doğrulanmış 2014 büyü kaydı Engine biçimine çevrilemedi.",
    );
  }
  const spell = adapted.spell as AnyRecord;
  const effects = Array.isArray(spell.effects) ? spell.effects as AnyRecord[] : [];
  if (spell.id !== payload.spell_id || spell.ruleset !== "dnd5e-2014" || effects.length === 0) {
    return fail("SPELL_ENGINE_CATALOG_BINDING_MISMATCH", "Kanonik büyü kaydı komuttaki büyü kimliğiyle eşleşmiyor.");
  }
  const sheet = contextValue.approved_sheet;
  const turn = contextValue.turn;
  const target = contextValue.target_state;
  const receipt = contextValue.receipt;
  const resources = contextValue.resources;
  if (!isRecord(sheet) || !isRecord(sheet.spellcasting) || !isRecord(turn) ||
      !isRecord(target) || !isRecord(receipt) || !isRecord(receipt.result) || !isRecord(resources)) {
    return fail("SPELL_ENGINE_CONTEXT_SHAPE_INVALID", "Karakter, sıra, hedef veya S-02 makbuz snapshot'ı eksik.", 502);
  }

  const result = receipt.result;
  const targetId = result.target_actor_id;
  const targetAc = target.armor_class;
  const targetStateRevision = target.state_revision;
  const typedReceipts = contextValue.roll_receipts;
  const casterLevel = Number(sheet.level);
  const slotLevel = Number(payload.slot_level);
  if (typeof targetId !== "string" || !sameNumber(targetAc, result.target_ac) ||
      !Number.isSafeInteger(targetStateRevision) || !Array.isArray(typedReceipts) ||
      !Number.isInteger(casterLevel) || casterLevel < 1 || casterLevel > 20 ||
      !Number.isInteger(slotLevel) || slotLevel < 0 || slotLevel > 9 ||
      result.roll_kind !== "spell_attack" || result.spell_id !== spell.id ||
      result.encounter_id !== payload.encounter_id ||
      !sameNumber(result.encounter_revision, payload.expected_revision) ||
      !sameNumber(result.sheet_revision, payload.expected_character_revision) ||
      !sameNumber(result.slot_level, slotLevel)) {
    return fail("SPELL_ENGINE_S02_RECEIPT_CONTEXT_MISMATCH", "S-02 sonucu büyü, hedef veya snapshot revizyonlarıyla eşleşmiyor.");
  }
  if (effects.some((effect: AnyRecord) => isRecord(effect.save))) {
    return fail("SPELL_ENGINE_SAVE_RECEIPT_NOT_SUPPORTED", "Bu ilk bağlantı dilimi saldırı makbuzlarını kapsıyor; kurtulma atışı gerektiren büyüler kapalı tutuldu.");
  }
  if (effects.some((effect: AnyRecord) =>
      effect.kind !== "attack" && effect.kind !== "damage" &&
      !(isRecord(effect.trigger) && effect.trigger.event_type === "attack_resolved" &&
        effect.kind === "damage"))) {
    return fail("SPELL_ENGINE_EFFECT_NOT_SUPPORTED", "Büyü tarifi Resolver'ın mevcut güvenli saldırı/hasar kapsamının dışında.");
  }
  const primaryEffect = effects.find((effect: AnyRecord) =>
    effect.kind === "attack" && effect.effect_id === result.effect_id);
  if (!isRecord(primaryEffect)) return fail("SPELL_ENGINE_ATTACK_RECIPE_MISMATCH", "S-02 saldırısı kanonik büyünün saldırı efektine bağlanamadı.");
  const hasUnsupportedObjectOrSideEffect = effects.some((effect: AnyRecord) =>
    effect.kind !== "attack" && effect.kind !== "damage");
  if (hasUnsupportedObjectOrSideEffect) {
    return fail("SPELL_ENGINE_EFFECT_NOT_SUPPORTED", "Büyüde saldırı/hasar dışı ek bir etki bulunduğundan güvenli preflight yapılmadı.");
  }

  const operation = {
    state: "resolving",
    operation_id: request.operation_id,
    request_digest: request.request_digest,
    room_code: request.room_id,
    member_id: String(payload.caster_member_id),
    caster_id: String(payload.caster_member_id),
    spell_id: String(payload.spell_id),
    snapshot_revisions: {
      character: Number(payload.expected_character_revision),
      combat: Number(payload.expected_revision),
    },
  };
  const planInput: AnyRecord = {
    operation,
    action_run_id: request.operation_id,
    spell,
    slot_level: slotLevel,
    caster: {
      total_character_level: casterLevel,
      spellcasting: sheet.spellcasting,
    },
    action_economy: {
      action: turn.action_used !== true,
      bonus: turn.bonus_action_used !== true,
      reaction: turn.reaction_used !== true,
    },
    target_ids: [targetId],
    target_validation: "valid",
    attack_target_ids: { [String(result.effect_id)]: [targetId] },
    component_check: payload.components_validated === true ? "valid" : undefined,
  };
  if (slotLevel > 0) {
    const slotTotal = Number(resources.slot_total);
    const slotUsed = Number(resources.slot_used);
    planInput.resources = {
      pools: [{
        pool_id: "server:" + String(resources.kind) + ":" + String(slotLevel),
        kind: resources.kind,
        slot_level: slotLevel,
        available: Math.max(0, slotTotal - slotUsed),
      }],
    };
  } else {
    planInput.resources = null;
  }

  const prepared = engine.prepareCast(planInput);
  if (!isRecord(prepared) || !isRecord(prepared.mechanical_plan)) {
    return fail(
      typeof prepared?.code === "string" ? prepared.code : "SPELL_ENGINE_PLAN_REJECTED",
      typeof prepared?.message === "string" ? prepared.message : "Spell Engine bu büyü için güvenli bir plan oluşturamadı.",
    );
  }
  const plan = prepared.mechanical_plan as AnyRecord;
  if (!Array.isArray(plan.attack_instances) || plan.attack_instances.length !== 1 ||
      plan.attack_instances[0].effect_id !== result.effect_id ||
      plan.attack_instances[0].target_id !== targetId) {
    return fail("SPELL_ENGINE_ATTACK_PLAN_MISMATCH", "S-02 tek saldırı makbuzu, Engine'ın saldırı/hedef planıyla eşleşmiyor.");
  }

  const binding = {
    operation_id: operation.operation_id,
    request_digest: operation.request_digest,
    room_code: operation.room_code,
    member_id: operation.member_id,
    caster_id: operation.caster_id,
    spell_id: operation.spell_id,
    snapshot_revisions: operation.snapshot_revisions,
  };
  const attackInstanceId = String(result.effect_id) + ":attack:1";
  const attackRows = typedReceipts.filter((item: unknown) =>
    isRecord(item) && item.kind === "attack");
  const damageRows = typedReceipts.filter((item: unknown) =>
    isRecord(item) && item.kind === "damage");
  const expectedChildCount = result.hit === true ? 2 : 1;
  if (typedReceipts.length !== expectedChildCount || attackRows.length !== 1 ||
      damageRows.length !== (result.hit === true ? 1 : 0)) {
    return fail("SPELL_ENGINE_TYPED_RECEIPT_SET_INVALID", "S-02 saldırı/hasar alt makbuz kümesi eksik veya fazla.");
  }
  const attackRow = attackRows[0] as AnyRecord;
  const expectedAttackId = attackRow.receipt_id;
  if (typeof expectedAttackId !== "string" ||
      attackRow.parent_receipt_id !== receipt.id ||
      attackRow.room_id !== request.room_id ||
      attackRow.member_id !== payload.caster_member_id ||
      !sameNumber(attackRow.turn_no, result.turn_no) ||
      attackRow.spell_id !== spell.id ||
      attackRow.effect_id !== result.effect_id ||
      attackRow.scope !== "attack_instance" ||
      attackRow.target_id !== targetId ||
      attackRow.attack_instance_id !== attackInstanceId ||
      !sameNumber(attackRow.target_state_revision, targetStateRevision) ||
      !sameNumber(attackRow.encounter_revision, payload.expected_revision) ||
      !sameNumber(attackRow.sheet_revision, payload.expected_character_revision) ||
      attackRow.encounter_id !== payload.encounter_id ||
      !sameNumber(attackRow.natural, result.natural) ||
      !sameNumber(attackRow.total, result.total) ||
      !sameDice(attackRow.dice, result.dice) ||
      !validReceiptOperationBinding(attackRow, request.operation_id, request.request_digest)) {
    return fail("SPELL_ENGINE_ATTACK_RECEIPT_BINDING_INVALID", "Saldırı alt makbuzu hedef, büyü, işlem veya snapshot revizyonuyla eşleşmiyor.");
  }

  const rollReceipts: AnyRecord[] = [{
    ...binding,
    receipt_id: expectedAttackId,
    effect_id: result.effect_id,
    kind: "attack",
    scope: "attack_instance",
    target_id: targetId,
    target_state_revision: targetStateRevision,
    attack_instance_id: attackInstanceId,
    total: Number(attackRow.total),
    natural: Number(attackRow.natural),
  }];

  const damageEffectId = result.damage_effect_id;
  let damageRow: AnyRecord | null = null;
  if (result.hit === true) {
    damageRow = damageRows[0] as AnyRecord;
    if (typeof damageEffectId !== "string" ||
        typeof damageRow.receipt_id !== "string" ||
        damageRow.parent_receipt_id !== receipt.id ||
        damageRow.room_id !== request.room_id ||
        damageRow.member_id !== payload.caster_member_id ||
        !sameNumber(damageRow.turn_no, result.turn_no) ||
        damageRow.spell_id !== spell.id ||
        damageRow.effect_id !== damageEffectId ||
        damageRow.scope !== "attack_instance" ||
        damageRow.target_id !== targetId ||
        damageRow.attack_instance_id !== attackInstanceId ||
        !sameNumber(damageRow.target_state_revision, targetStateRevision) ||
        !sameNumber(damageRow.encounter_revision, payload.expected_revision) ||
        !sameNumber(damageRow.sheet_revision, payload.expected_character_revision) ||
        damageRow.encounter_id !== payload.encounter_id ||
        !sameNumber(damageRow.total, result.damage_total) ||
        damageRow.dice_expression !== result.damage_dice_formula ||
        damageRow.critical !== (result.critical === true) ||
        !sameDice(damageRow.dice, result.damage_dice) ||
        !validReceiptOperationBinding(damageRow, request.operation_id, request.request_digest) ||
        !sameNumber(result.damage_total, result.damage_dice_total) ||
        typeof result.damage_dice_formula !== "string" || typeof result.damage_type !== "string") {
      return fail("SPELL_ENGINE_DAMAGE_RECEIPT_BINDING_INVALID", "Hasar alt makbuzu hedef, büyü, işlem veya zar formülüyle eşleşmiyor.");
    }
    const damageEffect = effects.find((effect: AnyRecord) => effect.effect_id === damageEffectId);
    if (!isRecord(damageEffect)) return fail("SPELL_ENGINE_DAMAGE_RECIPE_MISMATCH", "S-02 hasar efekti kanonik katalogda bulunamadı.");
    const baseDice = resolver.damageExpression(damageEffect, spell, slotLevel, casterLevel);
    if (typeof baseDice !== "string" || baseDice !== damageRow.dice_expression) {
      return fail("SPELL_ENGINE_DAMAGE_FORMULA_MISMATCH", "S-02 zar formülü kanonik Resolver formülüyle eşleşmiyor.");
    }
    const expectedDamageDice = result.critical === true ? resolver.criticalDice(baseDice) : baseDice;
    if (typeof expectedDamageDice !== "string") return fail("SPELL_ENGINE_CRITICAL_FORMULA_INVALID", "Kritik hasar zar formülü çözümlenemedi.");
    rollReceipts.push({
      ...binding,
      receipt_id: damageRow.receipt_id,
      effect_id: damageEffectId,
      kind: "damage",
      scope: "attack_instance",
      target_id: targetId,
      target_state_revision: targetStateRevision,
      attack_instance_id: attackInstanceId,
      dice_expression: expectedDamageDice,
      total: Number(damageRow.total),
      critical: damageRow.critical === true,
    });
  } else if (result.hit !== false) {
    return fail("SPELL_ENGINE_ATTACK_OUTCOME_INVALID", "S-02 saldırı sonucunda açık isabet/ıskalama bilgisi yok.");
  }

  const operationContextReceipt = {
    ...binding,
    current_snapshot_revisions: { ...operation.snapshot_revisions },
    caster_level: casterLevel,
    total_character_level: casterLevel,
  };
  const targetValidationReceipt = {
    ...binding,
    target_ids: [targetId],
    attack_instances: plan.attack_instances,
  };
  const allowedReceiptIds = new Set(rollReceipts.map((item) => item.receipt_id));
  const resolverResult = resolver.resolve({
    operation,
    spell,
    plan,
    operation_context_receipt: operationContextReceipt,
    verifyOperationContext: (candidate: AnyRecord) =>
      isRecord(candidate) && candidate.operation_id === operation.operation_id &&
      candidate.request_digest === operation.request_digest &&
      candidate.member_id === operation.member_id && candidate.spell_id === operation.spell_id,
    target_validation_receipt: targetValidationReceipt,
    verifyTargetValidation: (candidate: AnyRecord) =>
      isRecord(candidate) && candidate.operation_id === operation.operation_id &&
      candidate.request_digest === operation.request_digest &&
      Array.isArray(candidate.target_ids) && candidate.target_ids.length === 1 &&
      candidate.target_ids[0] === targetId,
    caster_level: casterLevel,
    total_character_level: casterLevel,
    target_snapshots: {
      [targetId]: {
        actorId: targetId,
        armorClass: Number(targetAc),
        stateRevision: Number(targetStateRevision),
      },
    },
    roll_receipts: rollReceipts,
    verifyReceipt: (candidate: AnyRecord) => {
      if (!isRecord(candidate) || !allowedReceiptIds.has(String(candidate.receipt_id))) return false;
      if (candidate.kind === "attack") {
        return candidate.receipt_id === expectedAttackId &&
          candidate.effect_id === result.effect_id &&
          candidate.target_id === targetId &&
          sameNumber(candidate.target_state_revision, targetStateRevision) &&
          candidate.attack_instance_id === attackInstanceId &&
          sameNumber(candidate.natural, attackRow.natural) &&
          sameNumber(candidate.total, attackRow.total);
      }
      return damageRow !== null &&
        candidate.receipt_id === damageRow.receipt_id &&
        candidate.effect_id === damageEffectId &&
        candidate.target_id === targetId &&
        sameNumber(candidate.target_state_revision, targetStateRevision) &&
        candidate.attack_instance_id === attackInstanceId &&
        candidate.dice_expression === (rollReceipts[1]?.dice_expression ?? null) &&
        sameNumber(candidate.total, damageRow.total) &&
        candidate.critical === (damageRow.critical === true);
    },
  });

  if (!isRecord(resolverResult) || resolverResult.status !== "resolved" ||
      !isRecord(resolverResult.mechanical_result) ||
      !Array.isArray(resolverResult.event_drafts)) {
    return fail(
      typeof resolverResult?.code === "string" ? resolverResult.code : "SPELL_RESOLVER_REJECTED",
      typeof resolverResult?.message === "string" ? resolverResult.message : "Spell Resolver bu S-02 makbuzunu çözümlenemedi olarak işaretledi.",
    );
  }
  const mechanicalResult = resolverResult.mechanical_result as AnyRecord;
  const attacks = mechanicalResult.attacks;
  if (!Array.isArray(attacks) || attacks.length !== 1 ||
      attacks[0].target_id !== targetId ||
      attacks[0].outcome !== (result.hit === true ? "hit" : "miss") ||
      attacks[0].critical !== (result.critical === true)) {
    return fail("SPELL_RESOLVER_ATTACK_RESULT_MISMATCH", "Resolver'ın saldırı sonucu S-02'nin sunucu zar makbuzuyla eşleşmiyor.");
  }
  if (result.hit === true) {
    const drafts = resolverResult.event_drafts;
    if (drafts.length !== 1 || drafts[0].targetActorId !== targetId ||
        drafts[0].eventType !== "damage" || !isRecord(drafts[0].payload) ||
        !sameNumber(drafts[0].payload.amount, result.damage_total) ||
        drafts[0].payload.damageType !== result.damage_type) {
      return fail("SPELL_RESOLVER_DAMAGE_RESULT_MISMATCH", "Resolver'ın ürettiği hasar olayı S-02'nin doğrulanmış hasarıyla eşleşmiyor.");
    }
  } else if (resolverResult.event_drafts.length !== 0) {
    return fail("SPELL_RESOLVER_MISS_APPLIED_DAMAGE", "Iskalamada hasar olayı üretildi; işlem güvenli biçimde durduruldu.");
  }

  return {
    ok: true,
    summary: {
      status: "resolved",
      operation_id: request.operation_id,
      request_digest: request.request_digest,
      s02_receipt_id: receipt.id,
      spell_roll_receipt_ids: typedReceipts.map((item: AnyRecord) => item.receipt_id),
      target_state_revision: targetStateRevision,
      spell_id: spell.id,
      engine_version: "1.2.0",
      resolver_version: "v1",
      target_id: targetId,
      outcome: result.hit === true ? "hit" : "miss",
      damage_events: resolverResult.event_drafts.length,
      commit_authority: "gm_v5_cast_spell_owner_v3",
    },
  };
}


export async function preflightSpellSaveCast(
  fetchImpl: typeof fetch,
  supabaseUrl: string,
  serviceKey: string,
  request: SpellPreflightRequest,
): Promise<AnyRecord> {
  const payload = request.payload;
  const receiptId = payload.s02_receipt_id;
  const targetId = payload.save_target_member_id;
  if (typeof receiptId !== "string" || typeof targetId !== "string") {
    return fail("SPELL_ENGINE_SAVE_RECEIPT_REQUIRED", "Kurtulma büyüsü için S-02 kurtulma makbuzu ve oyuncu hedefi gerekli.");
  }
  const contextResponse = await fetchImpl(
    supabaseUrl.replace(/\/+$/, "") + "/rest/v1/rpc/gm_v5_get_spell_save_cast_context_v2",
    {
      method: "POST",
      headers: { apikey: serviceKey, "Content-Type": "application/json", Accept: "application/json" },
      body: JSON.stringify({
        p_room_id: request.room_id,p_world_id: request.world_id,p_campaign_id: request.campaign_id,
        p_encounter_id: payload.encounter_id,p_expected_revision: payload.expected_revision,
        p_expected_character_revision: payload.expected_character_revision,
        p_expected_turn_revision: payload.expected_turn_revision,p_caster_member_id: payload.caster_member_id,
        p_spell_id: payload.spell_id,p_slot_level: payload.slot_level,p_target_member_id: targetId,
        p_s02_receipt_id: receiptId,p_operation_id: request.operation_id,p_request_digest: request.request_digest,
      }),
      cache: "no-store",
    },
  ).catch(() => null);
  if (!contextResponse?.ok) return fail("SPELL_ENGINE_SAVE_CONTEXT_REJECTED", "S-02 kurtulma makbuzu veya büyücü bağlamı doğrulanamadı.", 409);
  const contextValue = await contextResponse.json().catch(() => null);
  if (!isRecord(contextValue) || contextValue.status !== "ready" ||
      !isRecord(contextValue.save_context) || contextValue.save_context.status !== "ready" ||
      !isRecord(contextValue.save_context.roll_receipt) ||
      !isRecord(contextValue.catalog_row) || !isRecord(contextValue.approved_sheet) ||
      !isRecord(contextValue.approved_sheet.spellcasting) || !isRecord(contextValue.turn) ||
      !isRecord(contextValue.resources) || !isRecord(contextValue.target_state)) {
    return fail("SPELL_ENGINE_SAVE_CONTEXT_INVALID", "S-02 makbuzu ile yetkili büyücü/karşılaşma bağlamı eşleşmiyor.", 409);
  }
  const saveContext = contextValue.save_context;
  const damageContext = contextValue.damage_context;
  if (!isRecord(damageContext) || damageContext.kind !== "damage" ||
      damageContext.scope !== "target" || damageContext.target_id !== targetId ||
      damageContext.effect_id !== payload.save_effect_id || damageContext.critical !== false ||
      typeof damageContext.dice_expression !== "string" ||
      !Number.isSafeInteger(damageContext.total) || !Array.isArray(damageContext.dice)) {
    return fail("SPELL_ENGINE_DAMAGE_RECEIPT_INVALID", "S-02 hasar makbuzu bulunamadı veya hedefle eşleşmiyor.", 409);
  }
  const globals = globalThis as unknown as RuntimeGlobals;
  const engine = globals.GMSpellEngineV1;
  const resolver = globals.GMSpellResolverV1;
  const catalog = globals.GMSpellCatalogAdapterV1;
  if (!engine || !resolver || !catalog) return fail("SPELL_ENGINE_BUNDLE_MISSING", "Spell Engine/Resolver paketi bulunamadı.", 500);
  const adapted = catalog.adaptCatalogRow(contextValue.catalog_row, null);
  if (!isRecord(adapted) || adapted.ok !== true || !isRecord(adapted.spell)) {
    return fail("SPELL_ENGINE_CATALOG_ADAPTER_REJECTED", "Kanonik 2014 büyü tarifi doğrulanamadı.");
  }
  const spell = adapted.spell;
  const effects = asRecordArray(spell.effects);
  const effect = effects.find((item) => item.effect_id === payload.save_effect_id);
  const save = effect && isRecord(effect.save) ? effect.save : null;
  const damage = effect && isRecord(effect.damage) ? effect.damage : null;
  if (!effect || effect.kind !== "damage" || !save || !damage ||
      !isRecord(effect.target) || effect.target.entity_type !== "creature" ||
      effect.target.role !== "selected_target" ||
      !isRecord(effect.target.count) || effect.target.count.minimum !== 1 ||
      effect.target.count.maximum !== 1 || effect.target.area !== null ||
      !isRecord(effect.trigger) || effect.trigger.event_type !== "spell_cast" ||
      !["none","half","full"].includes(String(save.damage_on_success)) ||
      !["none","half","full"].includes(String(save.damage_on_failure))) {
    return fail("SPELL_ENGINE_SAVE_RECIPE_UNSUPPORTED", "Yalnız tek oyuncu hedefli, typed none/half/full hasarlı kurtulma büyüsü desteklenir.");
  }

  const roll = saveContext.roll_receipt as AnyRecord;
  const resolverSaveAbility = canonicalSavingAbility(save.ability);
  const receiptSaveAbility = canonicalSavingAbility(roll.ability);
  if (roll.kind !== "saving_throw" || roll.scope !== "target" || roll.effect_id !== effect.effect_id ||
      roll.target_id !== targetId || !resolverSaveAbility || receiptSaveAbility !== resolverSaveAbility ||
      !Number.isSafeInteger(roll.total) || !Number.isSafeInteger(saveContext.save_dc) ||
      !sameNumber(roll.dc, saveContext.save_dc) || typeof roll.total !== "number" ||
      typeof saveContext.save_dc !== "number" || typeof roll.success !== "boolean" ||
      typeof roll.auto_failure !== "boolean") {
    return fail("SPELL_ENGINE_SAVE_RECEIPT_INVALID", "S-02 kurtulma makbuzu yetenek, hedef veya DC ile uyuşmuyor.");
  }
  const casterLevel = Number(contextValue.approved_sheet.level);
  const slotLevel = Number(payload.slot_level);
  const revisions = { character: Number(payload.expected_character_revision), combat: Number(payload.expected_revision) };
  const binding = bindingForSave(request, payload, revisions);
  const operation = { state: "resolving", ...binding };
  const prepared = engine.prepareCast({
    operation, action_run_id: request.operation_id, spell, slot_level: slotLevel,
    caster: { total_character_level: casterLevel, spellcasting: contextValue.approved_sheet.spellcasting },
    action_economy: {
      action: contextValue.turn.action_used !== true,
      bonus: contextValue.turn.bonus_action_used !== true,
      reaction: contextValue.turn.reaction_used !== true,
    },
    target_ids: [targetId], target_validation: "valid",
    component_check: payload.components_validated === true ? "valid" : undefined,
    resources: slotLevel > 0 ? { pools: [{
      pool_id: "server:" + String(contextValue.resources.kind) + ":" + String(slotLevel),
      kind: contextValue.resources.kind, slot_level: slotLevel,
      available: Math.max(0, Number(contextValue.resources.slot_total)-Number(contextValue.resources.slot_used)),
    }] } : null,
  });
  if (!isRecord(prepared) || !isRecord(prepared.mechanical_plan)) return fail("SPELL_ENGINE_PLAN_REJECTED", "Büyü planı hazırlanamadı.");
  const plan = prepared.mechanical_plan;
  const saveDc = Number(saveContext.save_dc);
  const resolverResult = resolver.resolve({
    operation, spell, plan,
    operation_context_receipt: {
      ...binding, current_snapshot_revisions: revisions, caster_level: casterLevel,
      total_character_level: casterLevel, spell_save_dc: saveDc,
    },
    verifyOperationContext: (candidate: AnyRecord) =>
      candidate.operation_id === request.operation_id && candidate.request_digest === request.request_digest,
    target_validation_receipt: { ...binding, target_ids: [targetId], attack_instances: [] },
    verifyTargetValidation: (candidate: AnyRecord) =>
      candidate.operation_id === request.operation_id && candidate.request_digest === request.request_digest &&
      Array.isArray(candidate.target_ids) && candidate.target_ids.length === 1 && candidate.target_ids[0] === targetId,
    caster_level: casterLevel, total_character_level: casterLevel, save_dc: saveDc,
    target_snapshots: {
      [targetId]: { actorId: targetId, armorClass: Number(contextValue.target_state.armor_class),
        stateRevision: Number(saveContext.target_state_revision) },
    },
    roll_receipts: [
      {
        ...binding,
        receipt_id: damageContext.receipt_id, effect_id: damageContext.effect_id, kind: "damage",
        scope: "target", target_id: damageContext.target_id,
        dice_expression: damageContext.dice_expression, critical: false,
        total: damageContext.total,
      },
      {
        ...binding,
        receipt_id: roll.receipt_id, effect_id: roll.effect_id, kind: "saving_throw",
        scope: "target", target_id: roll.target_id, ability: resolverSaveAbility,
        total: roll.total, success: roll.success, natural: roll.natural,
        auto_failure: roll.auto_failure,
      },
    ],
    verifyReceipt: (candidate: AnyRecord) => {
      if (candidate.kind === "damage") {
        return candidate.receipt_id === damageContext.receipt_id &&
          candidate.effect_id === effect.effect_id && candidate.target_id === targetId &&
          candidate.dice_expression === damageContext.dice_expression &&
          candidate.critical === false && sameNumber(candidate.total, damageContext.total);
      }
      return candidate.receipt_id === roll.receipt_id &&
        candidate.kind === "saving_throw" && candidate.effect_id === effect.effect_id &&
        candidate.target_id === targetId && candidate.ability === resolverSaveAbility &&
        sameNumber(candidate.total, roll.total);
    },
  });
  if (!isRecord(resolverResult) || resolverResult.status !== "resolved" ||
      !Array.isArray(resolverResult.event_drafts)) {
    return fail(String(resolverResult?.code ?? "SPELL_RESOLVER_REJECTED"),
      String(resolverResult?.message ?? "Kurtulma makbuzu Resolver tarafından reddedildi."));
  }
  const drafts = resolverResult.event_drafts;
  if (drafts.length !== 1 || drafts[0].targetActorId !== targetId ||
      drafts[0].eventType !== "damage" || !isRecord(drafts[0].payload) ||
      !Number.isSafeInteger(drafts[0].payload.amount) ||
      drafts[0].payload.damageType !== damage.type) {
    return fail("SPELL_RESOLVER_SAVE_EFFECT_INVALID", "Resolver kurtulma sonucundan tek bir doğrulanmış hasar olayı üretmedi.");
  }
  return {
    ok: true,
    owner_effects: [{
      effect_id: effect.effect_id,
      target_actor_id: targetId,
      amount: drafts[0].payload.amount,
      damage_type: drafts[0].payload.damageType,
    }],
    summary: {
      status: "resolved", operation_id: request.operation_id, request_digest: request.request_digest,
      spell_id: spell.id, target_id: targetId, save_effect_id: effect.effect_id,
      save_receipt_id: roll.receipt_id, save_dc: saveDc, save_total: roll.total,
      save_success: roll.success, damage: drafts[0].payload.amount,
      commit_authority: "gm_v5_cast_spell_save_owner_v1",
    },
  };
}


export async function preflightSpellAreaSaveCast(
  fetchImpl: typeof fetch,
  supabaseUrl: string,
  serviceKey: string,
  request: SpellPreflightRequest,
): Promise<AnyRecord> {
  const payload=request.payload;
  const receiptId=payload.s02_receipt_id;
  const targetIds=payload.save_target_actor_ids;
  const effectId=payload.save_effect_id;
  const expectedSceneRevision=payload.expected_scene_revision;
  const areaOriginX=payload.area_origin_x;
  const areaOriginY=payload.area_origin_y;
  const hasAreaOriginX=areaOriginX!==undefined;
  const hasAreaOriginY=areaOriginY!==undefined;
  const isBurningHands=payload.spell_id==="burning_hands";
  const isFireball=payload.spell_id==="fireball";
  const isAreaObjectIgnition=isBurningHands||isFireball;
  const areaDirection=payload.area_direction;
  const validConeDirection=["north","north_east","east","south_east","south","south_west","west","north_west"].includes(String(areaDirection));
  if(hasAreaOriginX!==hasAreaOriginY ||
     hasAreaOriginX && (!Number.isSafeInteger(areaOriginX) || Number(areaOriginX)<0 || Number(areaOriginX)>59 ||
       !Number.isSafeInteger(areaOriginY) || Number(areaOriginY)<0 || Number(areaOriginY)>43)) {
    return fail("SPELL_ENGINE_AREA_ORIGIN_INVALID","Alan büyüsünün başlangıç noktası geçersiz.");
  }
  if(typeof receiptId!=="string" || typeof effectId!=="string" ||
     !Number.isSafeInteger(expectedSceneRevision) || Number(expectedSceneRevision)<1 ||
     !/^[a-z0-9_]{1,120}$/.test(effectId) ||
     !Array.isArray(targetIds) || targetIds.length>100 || (!isAreaObjectIgnition && targetIds.length<1) ||
     targetIds.some((id)=>typeof id!=="string" || id.length<1 || id.length>100 || id.trim()!==id) ||
     new Set(targetIds).size!==targetIds.length ||
     (isBurningHands && (effectId!=="burning_hands_cone_dexterity_save_fire_damage" ||
       !validConeDirection || !hasAreaOriginX || !Number.isSafeInteger(areaOriginX) ||
       !Number.isSafeInteger(areaOriginY) || Number(areaOriginX)<0 || Number(areaOriginX)>59 ||
       Number(areaOriginY)<0 || Number(areaOriginY)>43)) ||
     (isFireball && (effectId!=="fireball_creature_save_damage" || !hasAreaOriginX || areaDirection!==undefined || targetIds.length!==0)) ||
     (!isAreaObjectIgnition && areaDirection!==undefined)) {
    return fail("SPELL_ENGINE_AREA_SAVE_INPUT_INVALID","Alan büyüsü için makbuz, efekt kimliği ve tekrarsız hedef listesi gerekli.");
  }

  let response: Response;
  try {
    const usePointSphereRpc=hasAreaOriginX && !isBurningHands;
    response=await fetchImpl(
      supabaseUrl.replace(/\/+$/,"")+(usePointSphereRpc
        ? "/rest/v1/rpc/s02_roll_gm_spell_area_save_v2"
        : "/rest/v1/rpc/s02_roll_gm_spell_area_save_v1"),
      {
        method:"POST",
        headers:{apikey:serviceKey,"Content-Type":"application/json",Accept:"application/json"},
        body:JSON.stringify({
          p_room_id:request.room_id,p_world_id:request.world_id,p_campaign_id:request.campaign_id,
          p_encounter_id:payload.encounter_id,p_expected_revision:payload.expected_revision,
          p_expected_character_revision:payload.expected_character_revision,
          p_expected_turn_revision:payload.expected_turn_revision,
          p_expected_scene_revision:expectedSceneRevision,
          p_caster_member_id:payload.caster_member_id,p_spell_id:payload.spell_id,
          p_slot_level:payload.slot_level,p_effect_id:effectId,p_target_actor_ids:targetIds,
          p_operation_id:request.operation_id,p_request_digest:request.request_digest,
          ...(usePointSphereRpc ? {
            p_area_origin_x:areaOriginX??null,p_area_origin_y:areaOriginY??null,
          } : {
            p_area_direction:isBurningHands?areaDirection:null,
            p_area_origin_x:isBurningHands?areaOriginX:null,
            p_area_origin_y:isBurningHands?areaOriginY:null,
          }),
        }),
        cache:"no-store",
      },
    );
  } catch {
    return fail("SPELL_ENGINE_AREA_SAVE_UNAVAILABLE","Alan büyüsü için S-02 sunucu zarına ulaşılamadı.",503);
  }
  if(!response.ok) {
    const detail=await response.text().catch(()=>"");
    const code=detail.match(/S02_SPELL_AREA_[A-Z0-9_]+/)?.[0]??"S02_SPELL_AREA_SAVE_REJECTED";
    return fail(code,"S-02 alan kurtulma makbuzu üretilemedi.");
  }
  const context=await response.json().catch(()=>null);
  if(!isRecord(context) || context.status!=="ready" ||
     context.spell_id!==payload.spell_id || context.effect_id!==effectId ||
     context.request_digest!==request.request_digest || context.scene_revision!==expectedSceneRevision ||
     (isBurningHands
       ? (context.area_shape!=="cone" || context.area_direction!==areaDirection ||
          !Array.isArray(context.area_origin) ||
          JSON.stringify(context.area_origin)!==JSON.stringify([areaOriginX,areaOriginY]) ||
          context.area_length_cells!==3)
       : (hasAreaOriginX ? (!isRecord(context.area_origin) || context.area_origin.kind!=="point" ||
          context.area_origin.x!==areaOriginX || context.area_origin.y!==areaOriginY ||
          (isFireball && context.area_origin.radius_cells!==4)) : context.area_origin!==null)) ||
     (isFireball && (context.area_shape!=="sphere" ||
       context.area_propagation!=="fireball_corner_spread_grid_flood_fill")) ||
     (isAreaObjectIgnition && !Array.isArray(context.object_entity_ids)) ||
     !Array.isArray(context.target_actor_ids) ||
     (context.target_actor_ids as unknown[]).length>100 ||
     (context.target_actor_ids as unknown[]).some((id)=>typeof id!=="string" || id.length<1 || id.length>100 || id.trim()!==id) ||
     new Set(context.target_actor_ids as string[]).size!==(context.target_actor_ids as string[]).length ||
     (!(isFireball && targetIds.length===0) &&
       JSON.stringify((context.target_actor_ids as string[]).slice().sort())!==JSON.stringify((targetIds as string[]).slice().sort())) ||
     !isRecord(context.catalog_row) || !isRecord(context.approved_sheet) ||
     !isRecord(context.approved_sheet.spellcasting) ||
     !isRecord(context.encounter) || !isRecord(context.turn) ||
     !isRecord(context.resources) || !isRecord(context.caster_state) ||
     !Array.isArray(context.target_states) || !Array.isArray(context.target_results) ||
     !Array.isArray(context.roll_receipts) || !isRecord(context.damage_context) ||
     !isRecord(context.engine_context)) {
    return fail("SPELL_ENGINE_AREA_SAVE_CONTEXT_INVALID","S-02 batch makbuzunun savaş, hedef veya büyü bağlamı eksik.",409);
  }

  const resolvedTargetIds=(context.target_actor_ids as string[]).slice();
  const objectEntityIds=Array.isArray(context.object_entity_ids)?(context.object_entity_ids as string[]).slice():[];
  if(objectEntityIds.some((id)=>typeof id!=="string" || id.length<1 || id.length>128 || id.trim()!==id) ||
     new Set(objectEntityIds).size!==objectEntityIds.length ||
     (isAreaObjectIgnition && context.object_target_policy!=="asset_flammable_true_unworn_uncarried_unburned") ||
     (!isAreaObjectIgnition && objectEntityIds.length!==0)) {
    return fail("SPELL_ENGINE_AREA_OBJECT_TARGETS_INVALID","Sunucu yanıcı nesne listesi geçersiz.",409);
  }
  const targetStateById=new Map<string,AnyRecord>();
  for(const row of context.target_states as unknown[]) {
    if(!isRecord(row) || typeof row.actor_id!=="string" ||
       !Number.isSafeInteger(row.state_revision) || !Number.isSafeInteger(row.source_revision) ||
       !["player","npc"].includes(String(row.actor_type)) || targetStateById.has(row.actor_id)) {
      return fail("SPELL_ENGINE_AREA_TARGET_SNAPSHOT_INVALID","Hedeflerden birinin güncel savaşçı snapshot'ı geçersiz.",409);
    }
    targetStateById.set(row.actor_id,row);
  }
  if(targetStateById.size!==resolvedTargetIds.length || resolvedTargetIds.some((id)=>!targetStateById.has(id))) {
    return fail("SPELL_ENGINE_AREA_TARGET_SET_MISMATCH","S-02 hedef snapshot listesi istenen hedeflerle bire bir eşleşmiyor.",409);
  }

  const resultsById=new Map<string,AnyRecord>();
  for(const row of context.target_results as unknown[]) {
    if(!isRecord(row) || typeof row.target_id!=="string" ||
       !Number.isSafeInteger(row.total) || !Number.isSafeInteger(row.save_dc) ||
       typeof row.success!=="boolean" || resultsById.has(row.target_id)) {
      return fail("SPELL_ENGINE_AREA_SAVE_RESULTS_INVALID","Hedef kurtulma sonuçlarından biri geçersiz veya yinelenmiş.",409);
    }
    resultsById.set(row.target_id,row);
  }
  if(resultsById.size!==resolvedTargetIds.length || resolvedTargetIds.some((id)=>!resultsById.has(id))) {
    return fail("SPELL_ENGINE_AREA_SAVE_RESULT_SET_MISMATCH","Her hedef için ayrı kurtulma sonucu bulunmalı.",409);
  }

  const damageContext=context.damage_context;
  if(damageContext.kind!=="damage" || damageContext.scope!=="effect" ||
     damageContext.target_id!==null || damageContext.effect_id!==effectId ||
     damageContext.spell_id!==payload.spell_id || damageContext.critical!==false ||
     typeof damageContext.dice_expression!=="string" ||
     !Number.isSafeInteger(damageContext.total) || !Array.isArray(damageContext.dice)) {
    return fail("SPELL_ENGINE_AREA_DAMAGE_RECEIPT_INVALID","Alan büyüsünün ortak hasar makbuzu geçersiz.",409);
  }

  const globals=globalThis as unknown as RuntimeGlobals;
  const engine=globals.GMSpellEngineV1;
  const resolver=globals.GMSpellResolverV1;
  const catalog=globals.GMSpellCatalogAdapterV1;
  if(!engine || !resolver || !catalog) return fail("SPELL_ENGINE_BUNDLE_MISSING","Spell Engine/Resolver paketi bulunamadı.",500);
  const adapted=catalog.adaptCatalogRow(context.catalog_row,null);
  if(!isRecord(adapted) || adapted.ok!==true || !isRecord(adapted.spell)) {
    return fail("SPELL_ENGINE_CATALOG_ADAPTER_REJECTED","Kanonik 2014 büyü tarifi doğrulanamadı.");
  }
  const spell=adapted.spell;
  const effects=asRecordArray(spell.effects);
  const effect=effects.find((item)=>item.effect_id===effectId);
  const save=effect && isRecord(effect.save)?effect.save:null;
  const damage=effect && isRecord(effect.damage)?effect.damage:null;
  const target=effect && isRecord(effect.target)?effect.target:null;
  const area=target && isRecord(target.area)?target.area:null;
  const areaSize=area && isRecord(area.area_size)?area.area_size:null;
  const isPointSphere=area?.kind==="point" && area?.shape==="sphere";
  const objectEffect=effects.find((item)=>item.effect_id===(isBurningHands
    ? "burning_hands_ignite_flammable_objects" : "fireball_ignite_unattended_flammable_objects"));
  const validObjectIgnitionEffect=!!objectEffect && objectEffect.kind==="object_ignition" &&
    isRecord(objectEffect.trigger) && objectEffect.trigger.event_type==="spell_cast" &&
    objectEffect.trigger.actor_role==="caster" && objectEffect.trigger.activation==="automatic" &&
    isRecord(objectEffect.target) && objectEffect.target.entity_type==="object" &&
    objectEffect.target.role==="affected_object" && isRecord(objectEffect.target.area) &&
    isRecord(objectEffect.target.area.area_size) && objectEffect.target.area.area_size.unit==="feet" &&
    isRecord(objectEffect.details) && objectEffect.details.excludes_worn_objects===true &&
    objectEffect.details.excludes_carried_objects===true && objectEffect.details.ignites_flammable_objects===true &&
    (isBurningHands
      ? (objectEffect.target.area.kind==="self" && objectEffect.target.area.shape==="cone" &&
         objectEffect.target.area.area_size.length===15)
      : (objectEffect.target.area.kind==="point" && objectEffect.target.area.shape==="sphere" &&
         objectEffect.target.area.area_size.radius===20));
  const validCreatureTarget=target && target.entity_type==="creature" && (
    target.role==="all_eligible_creatures" && isRecord(target.area) ||
    (!isAreaObjectIgnition && target.role==="selected_target" && isRecord(target.count) &&
      target.count.unit==="creatures" && Number.isSafeInteger(target.count.maximum) &&
      Number(target.count.maximum)>=2 && Number(target.count.maximum)<=100)
  );
  const areaRadiusFeet=isRecord(area?.area_size)?(isBurningHands?area.area_size.length:area.area_size.radius):null;
  const validBurningHandsDamage=isBurningHands && !!target && target.role==="all_eligible_creatures" &&
    area?.kind==="self" && area?.shape==="cone" && areaRadiusFeet===15 && areaSize?.unit==="feet" &&
    !!damage && !!save && damage.type==="fire" && damage.dice==="3d6" && isRecord(damage.per_slot_level) &&
    damage.per_slot_level.dice==="1d6" && damage.per_slot_level.type==="fire" && save.ability==="dexterity";
  const validFireballDamage=isFireball && !!target && target.role==="all_eligible_creatures" &&
    area?.kind==="point" && area?.shape==="sphere" && areaRadiusFeet===20 && areaSize?.unit==="feet" &&
    !!damage && !!save && damage.type==="fire" && damage.dice==="8d6" && isRecord(damage.per_slot_level) &&
    damage.per_slot_level.dice==="1d6" && damage.per_slot_level.type==="fire" && save.ability==="dexterity" &&
    isRecord(target.range) && target.range.kind==="point" && target.range.distance===150 && target.range.unit==="feet";
  if((isAreaObjectIgnition ? effects.length!==2 : effects.length!==1) || !effect ||
     effect.kind!=="damage" || !save || !damage || !target || !validCreatureTarget ||
     ((isFireball && !isPointSphere) || (isBurningHands && isPointSphere) ||
       (!isAreaObjectIgnition && isPointSphere!==hasAreaOriginX)) ||
     !isRecord(effect.trigger) || effect.trigger.event_type!=="spell_cast" ||
     effect.trigger.actor_role!=="caster" ||
     !["none","half","full"].includes(String(save.damage_on_success)) ||
     !["none","half","full"].includes(String(save.damage_on_failure)) ||
     (isBurningHands && (!validObjectIgnitionEffect || !validBurningHandsDamage)) ||
     (isFireball && (!validObjectIgnitionEffect || !validFireballDamage)) ||
     (!isAreaObjectIgnition && damage.per_slot_level!==undefined && damage.per_slot_level!==null)) {
    return fail("SPELL_ENGINE_AREA_SAVE_RECIPE_UNSUPPORTED","Alan büyüsü için creature ve yanıcı nesne tarifleri 2014 katalog kaydıyla eşleşmiyor.");
  }

  const casterLevel=Number(context.engine_context.caster_level);
  const slotLevel=Number(payload.slot_level);
  const revisions={character:Number(payload.expected_character_revision),combat:Number(payload.expected_revision)};
  const binding=bindingForSave(request,payload,revisions);
  const operation={state:"resolving",...binding};
  const prepared=engine.prepareCast({
    operation,action_run_id:request.operation_id,spell,slot_level:slotLevel,
    caster:{total_character_level:casterLevel,spellcasting:context.approved_sheet.spellcasting},
    action_economy:{
      action:context.turn.action_used!==true,
      bonus:context.turn.bonus_action_used!==true,
      reaction:context.turn.reaction_used!==true,
    },
    target_ids:[...resolvedTargetIds],target_validation:"valid",
    component_check:payload.components_validated===true?"valid":undefined,
    resources:slotLevel>0?{pools:[{
      pool_id:"server:"+String(context.resources.kind)+":"+String(slotLevel),
      kind:context.resources.kind,slot_level:slotLevel,
      available:Math.max(0,Number(context.resources.slot_total)-Number(context.resources.slot_used)),
    }]}:null,
  });
  if(!isRecord(prepared) || !isRecord(prepared.mechanical_plan)) {
    return fail("SPELL_ENGINE_PLAN_REJECTED","Alan büyüsü için Spell Engine planı hazırlanamadı.");
  }
  const plan=prepared.mechanical_plan;
  if(!Array.isArray(plan.target_ids) || JSON.stringify(plan.target_ids)!==JSON.stringify(resolvedTargetIds)) {
    return fail("SPELL_ENGINE_AREA_PLAN_TARGET_MISMATCH","Spell Engine hedef planı imzalı hedef listesiyle uyuşmuyor.");
  }

  const receiptRows=asRecordArray(context.roll_receipts);
  if(receiptRows.length!==resolvedTargetIds.length+1) {
    return fail("SPELL_ENGINE_AREA_RECEIPT_SET_INVALID","Ortak hasar ve her hedefin kurtulma makbuzu eksiksiz değil.",409);
  }
  const damageReceipt=receiptRows.find((row)=>row.kind==="damage");
  const saveByTarget=new Map<string,AnyRecord>();
  for(const row of receiptRows.filter((candidate)=>candidate.kind==="saving_throw")) {
    if(typeof row.target_id!=="string" || saveByTarget.has(row.target_id)) {
      return fail("SPELL_ENGINE_AREA_SAVE_RECEIPT_DUPLICATE","Bir hedefe birden fazla kurtulma makbuzu bağlandı.",409);
    }
    saveByTarget.set(row.target_id,row);
  }
  if(!isRecord(damageReceipt) || damageReceipt.receipt_id!==damageContext.receipt_id ||
     damageReceipt.scope!=="effect" || damageReceipt.target_id!==null ||
     damageReceipt.effect_id!==effectId || !sameNumber(damageReceipt.total,damageContext.total) ||
     damageReceipt.dice_expression!==damageContext.dice_expression ||
     saveByTarget.size!==resolvedTargetIds.length || resolvedTargetIds.some((id)=>!saveByTarget.has(id))) {
    return fail("SPELL_ENGINE_AREA_RECEIPT_BINDING_INVALID","Ortak hasar veya hedef kurtulma makbuzları tarif/hedef listesiyle eşleşmiyor.",409);
  }

  const saveDc=Number(context.save_dc);
  const saveAbility=canonicalSavingAbility(save.ability);
  if(!saveAbility || canonicalSavingAbility(context.save_ability)!==saveAbility ||
     !Number.isSafeInteger(saveDc) || saveDc<1 || saveDc>40) {
    return fail("SPELL_ENGINE_AREA_SAVE_DC_INVALID","Büyünün kurtulma yeteneği veya DC değeri geçersiz.",409);
  }
  const targetSnapshots:AnyRecord={};
  const typedReceipts:AnyRecord[]=[{
    ...binding,
    receipt_id:damageReceipt.receipt_id,effect_id:effectId,kind:"damage",
    scope:"effect",target_id:null,dice_expression:damageContext.dice_expression,
    critical:false,total:damageContext.total,dice:damageContext.dice,
  }];
  for(const targetId of resolvedTargetIds) {
    const state=targetStateById.get(targetId)!;
    const result=resultsById.get(targetId)!;
    const row=saveByTarget.get(targetId)!;
    const natural=row.natural;
    if(row.kind!=="saving_throw" || row.scope!=="target" || row.effect_id!==effectId ||
       row.spell_id!==payload.spell_id || row.target_id!==targetId ||
       row.target_state_revision!==state.state_revision ||
       canonicalSavingAbility(row.ability)!==saveAbility || row.dc!==saveDc ||
       !sameNumber(row.total,result.total) || row.success!==result.success ||
       row.receipt_id!==result.receipt_id || row.auto_failure!==result.auto_failure ||
       typeof natural!=="number" || !Number.isSafeInteger(natural) || natural<1 || natural>20 ||
       !Array.isArray(row.dice)) {
      return fail("SPELL_ENGINE_AREA_TARGET_SAVE_RECEIPT_INVALID","Hedef kurtulma makbuzu kendi snapshot'ı veya sonucu ile eşleşmiyor.",409);
    }
    targetSnapshots[targetId]={
      actorId:targetId,
      armorClass:Number(state.armor_class),
      stateRevision:Number(state.state_revision),
    };
    typedReceipts.push({
      ...binding,
      receipt_id:row.receipt_id,effect_id:effectId,kind:"saving_throw",
      scope:"target",target_id:targetId,target_state_revision:row.target_state_revision,
      ability:saveAbility,total:row.total,success:row.success,natural:row.natural,
      auto_failure:row.auto_failure,dice:row.dice,
    });
  }

  const resolverResult=resolver.resolve({
    operation,spell,plan,
    operation_context_receipt:{
      ...binding,current_snapshot_revisions:revisions,
      caster_level:casterLevel,total_character_level:casterLevel,spell_save_dc:saveDc,
    },
    verifyOperationContext:(candidate:AnyRecord)=>
      candidate.operation_id===request.operation_id &&
      candidate.request_digest===request.request_digest,
    target_validation_receipt:{...binding,target_ids:[...resolvedTargetIds],attack_instances:[]},
    verifyTargetValidation:(candidate:AnyRecord)=>
      candidate.operation_id===request.operation_id &&
      candidate.request_digest===request.request_digest &&
      Array.isArray(candidate.target_ids) &&
      JSON.stringify(candidate.target_ids)===JSON.stringify(resolvedTargetIds),
    caster_level:casterLevel,total_character_level:casterLevel,save_dc:saveDc,
    target_snapshots:targetSnapshots,
    roll_receipts:typedReceipts,
    verifyReceipt:(candidate:AnyRecord)=>{
      if(candidate.kind==="damage") {
        return candidate.receipt_id===damageReceipt.receipt_id &&
          candidate.effect_id===effectId && candidate.scope==="effect" &&
          candidate.target_id===null && candidate.dice_expression===damageContext.dice_expression &&
          candidate.critical===false && sameNumber(candidate.total,damageContext.total);
      }
      const expected=saveByTarget.get(String(candidate.target_id));
      return !!expected && candidate.receipt_id===expected.receipt_id &&
        candidate.effect_id===effectId && candidate.scope==="target" &&
        candidate.target_id===expected.target_id && candidate.ability===saveAbility &&
        sameNumber(candidate.total,expected.total) && candidate.success===expected.success &&
        candidate.auto_failure===expected.auto_failure;
    },
  });
  if(!isRecord(resolverResult) || resolverResult.status!=="resolved" ||
     !Array.isArray(resolverResult.event_drafts)) {
    return fail(String(resolverResult?.code??"SPELL_RESOLVER_REJECTED"),
      String(resolverResult?.message??"Alan kurtulma sonuçları Resolver tarafından reddedildi."));
  }
  const drafts=resolverResult.event_drafts;
  const ownerEffects:AnyRecord[]=[];
  const seenTargets=new Set<string>();
  for(const draft of drafts) {
    if(!isRecord(draft) || typeof draft.targetActorId!=="string" ||
       !resolvedTargetIds.includes(draft.targetActorId) || seenTargets.has(draft.targetActorId) ||
       draft.effectId!==effectId || draft.eventType!=="damage" || !isRecord(draft.payload)) {
      return fail("SPELL_RESOLVER_AREA_EFFECT_INVALID","Resolver hedef başına bir adet doğrulanmış hasar olayı üretmedi.");
    }
    const amount=draft.payload.amount;
    const damageType=draft.payload.damageType;
    if(typeof amount!=="number" || !Number.isSafeInteger(amount) || amount<0 || damageType!==damage.type) {
      return fail("SPELL_RESOLVER_AREA_EFFECT_INVALID","Resolver hedef başına bir adet doğrulanmış hasar olayı üretmedi.");
    }
    seenTargets.add(draft.targetActorId);
    ownerEffects.push({
      effect_id:effectId,target_actor_id:draft.targetActorId,
      amount,damage_type:damageType,
    });
  }
  if(seenTargets.size!==resolvedTargetIds.length || ownerEffects.length!==resolvedTargetIds.length) {
    return fail("SPELL_RESOLVER_AREA_EFFECT_SET_INCOMPLETE","Her hedef için ayrı hasar sonucu eksik.");
  }

  return {
    ok:true,
    s02_area_receipt_id:context.receipt_id,
    resolved_target_actor_ids:resolvedTargetIds,
    owner_effects:ownerEffects,
    ignited_object_entity_ids:objectEntityIds,
    summary:{
      status:"resolved",operation_id:request.operation_id,request_digest:request.request_digest,
      spell_id:spell.id,effect_id:effectId,target_actor_ids:[...resolvedTargetIds],
      save_dc:saveDc,target_save_results:context.target_results,
      shared_damage:damageContext.total,damage_events:ownerEffects.length,
      commit_authority:"gm_v5_cast_spell_area_save_owner_v1",
      target_selection:"server_scene_authoritative",
      scene_revision:Number(context.scene_revision),
      area_origin:isBurningHands?[areaOriginX,areaOriginY]:(hasAreaOriginX?{kind:"point",x:areaOriginX,y:areaOriginY}:null),
      area_shape:isBurningHands?"cone":(isPointSphere?"sphere":null),
      area_direction:isBurningHands?areaDirection:null,
      ignited_object_entity_ids:objectEntityIds,
      ignitable_object_count:objectEntityIds.length,
    },
  };
}
