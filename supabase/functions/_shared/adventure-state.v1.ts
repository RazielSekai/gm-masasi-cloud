/**
 * Read-only canonical adventure state projection from dnd_get_gm_memory_v1.
 * The caller must fetch it through the authenticated room-scoped RPC and pass
 * the independently authenticated room UUID as expectedRoomId.
 * This module performs no I/O and never advances a node.
 */
type Dict = Record<string, unknown>;
type Issue = { code: string; path: string; message: string };
type CollectionName = "quests" | "clues" | "decisions" | "open_threads";
type QuestStatus = "offered" | "accepted" | "in_progress" | "ready_to_turn_in" | "completed" | "failed";
type CanonicalRecord = { ref: string; status?: QuestStatus | null };
type CollectionState = CanonicalRecord[] | null;

export type CanonicalAdventureState = {
  source: "dnd_get_gm_memory_v1";
  authority: "persisted_gm_memory_only";
  room_id: string;
  turn_no: number;
  memory_revision: number;
  collections: {
    quests: CollectionState;
    clues: CollectionState;
    decisions: CollectionState;
    open_threads: CollectionState;
  };
};

export type CanonicalStateResult =
  | { ok: true; state: CanonicalAdventureState; issues: [] }
  | { ok: false; state: null; issues: Issue[] };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const SLUG = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const QUEST_STATUSES = new Set(["offered", "accepted", "in_progress", "ready_to_turn_in", "completed", "failed"]);
const CONFIG: Record<CollectionName, { prefix: string; keys: readonly string[]; max: number }> = {
  quests: { prefix: "quest:", keys: ["key", "id", "quest_id"], max: 10 },
  clues: { prefix: "clue:", keys: ["key", "id", "slug", "clue_id"], max: 14 },
  decisions: { prefix: "decision:", keys: ["key", "id", "slug", "decision_id"], max: 12 },
  open_threads: { prefix: "thread:", keys: ["key", "id", "slug"], max: 12 },
};

function isRecord(value: unknown): value is Dict {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}
function add(issues: Issue[], code: string, path: string, message: string): void {
  issues.push({ code, path, message });
}
function sameId(a: unknown, b: unknown): boolean {
  return typeof a === "string" && typeof b === "string" && a.toLowerCase() === b.toLowerCase();
}
function readCollection(
  value: unknown,
  name: CollectionName,
  issues: Issue[]
): CollectionState {
  if (value === undefined) return null;
  if (!Array.isArray(value)) {
    add(issues, "canonical_collection_invalid", "gm_memory." + name, "Kanonik koleksiyon dizi olmalı.");
    return null;
  }
  const config = CONFIG[name];
  if (value.length > config.max) {
    add(issues, "canonical_collection_limit_exceeded", "gm_memory." + name, "Kanonik koleksiyon V4 kapasite sınırını aşıyor.");
  }
  const seen = new Set<string>();
  const records: CanonicalRecord[] = [];
  value.forEach((item, index) => {
    const path = "gm_memory." + name + "[" + index + "]";
    if (!isRecord(item)) {
      add(issues, "canonical_record_invalid", path, "Kanonik koleksiyon kaydı nesne olmalı.");
      return;
    }
    const raw = config.keys.map(key => item[key]).find(candidate =>
      typeof candidate === "string" && candidate.trim().length > 0
    );
    if (typeof raw !== "string") {
      add(issues, "canonical_identity_missing", path, "Kayıtta kararlı kimlik bulunamadı.");
      return;
    }
    const rawId = raw.trim().toLowerCase();
    const unprefixed = rawId.startsWith(config.prefix) ? rawId.slice(config.prefix.length) : rawId;
    if (unprefixed.length > 80 || !SLUG.test(unprefixed)) {
      add(issues, "canonical_identity_invalid", path, "Kayıt kimliği paket referansına dönüştürülebilir slug olmalı.");
      return;
    }
    const ref = config.prefix + unprefixed;
    if (seen.has(ref)) {
      add(issues, "canonical_identity_duplicate", path, "Aynı kanonik referans koleksiyonda birden fazla kez bulunuyor.");
      return;
    }
    seen.add(ref);
    if (name === "quests") {
      const status = typeof item.status === "string" && QUEST_STATUSES.has(item.status)
        ? item.status as QuestStatus : null;
      records.push({ ref, status });
    } else {
      records.push({ ref });
    }
  });
  return records;
}

/**
 * Validate the exact room-scoped payload shape returned by dnd_get_gm_memory_v1.
 * Missing collections remain null (unknown), never an authoritative empty list.
 */
export function validateCanonicalAdventureState(
  value: unknown,
  expectedRoomId: string
): CanonicalStateResult {
  const issues: Issue[] = [];
  if (!UUID.test(expectedRoomId)) {
    add(issues, "expected_room_id_invalid", "expectedRoomId", "Bağımsız sunucu oda UUID'si geçerli olmalı.");
    return { ok: false, state: null, issues };
  }
  if (!isRecord(value)) {
    add(issues, "canonical_snapshot_invalid", "$", "Kanonik GM hafıza okuması nesne olmalı.");
    return { ok: false, state: null, issues };
  }
  const allowed = ["room_id", "room_code", "turn_no", "memory_revision", "world_state", "gm_memory"];
  for (const key of Object.keys(value)) {
    if (!allowed.includes(key)) add(issues, "canonical_snapshot_unknown_key", key, "Okuma projeksiyonunda beklenmeyen alan var.");
  }
  if (!sameId(value.room_id, expectedRoomId)) {
    add(issues, "canonical_room_mismatch", "room_id", "Kanonik durum beklenen doğrulanmış odaya ait değil.");
  }
  if (!Number.isSafeInteger(value.turn_no) || (value.turn_no as number) < 0) {
    add(issues, "canonical_turn_invalid", "turn_no", "Oda turu sıfır veya daha büyük güvenli tam sayı olmalı.");
  }
  if (!Number.isSafeInteger(value.memory_revision) || (value.memory_revision as number) < 0) {
    add(issues, "canonical_revision_invalid", "memory_revision", "Hafıza revizyonu sıfır veya daha büyük güvenli tam sayı olmalı.");
  }
  if (!isRecord(value.gm_memory)) {
    add(issues, "canonical_memory_invalid", "gm_memory", "GM hafıza nesnesi eksik veya geçersiz.");
    return { ok: false, state: null, issues };
  }
  const rawRevision = value.gm_memory.revision;
  const memoryRevision = rawRevision === undefined ? 0 : rawRevision;
  if (!Number.isSafeInteger(memoryRevision) || memoryRevision !== value.memory_revision) {
    add(issues, "canonical_revision_mismatch", "gm_memory.revision", "RPC revizyonu ile GM hafıza içindeki revizyon eşleşmiyor.");
  }

  const collections = {
    quests: readCollection(value.gm_memory.quests, "quests", issues),
    clues: readCollection(value.gm_memory.clues, "clues", issues),
    decisions: readCollection(value.gm_memory.decisions, "decisions", issues),
    open_threads: readCollection(value.gm_memory.open_threads, "open_threads", issues),
  };
  if (issues.length) return { ok: false, state: null, issues };
  return {
    ok: true,
    state: {
      source: "dnd_get_gm_memory_v1",
      authority: "persisted_gm_memory_only",
      room_id: expectedRoomId,
      turn_no: value.turn_no as number,
      memory_revision: value.memory_revision as number,
      collections
    },
    issues: []
  };
}

export type CanonicalRequirementResult =
  | { status: "matched"; requirement_id: string; collection: CollectionName; ref: string }
  | { status: "missing"; requirement_id: string; reason: "canonical_state_missing" | "canonical_collection_missing" | "canonical_record_missing" | "canonical_value_mismatch" };

export function evaluateCanonicalStateRequirement(
  state: CanonicalAdventureState | null | undefined,
  requirement: {
    requirement_id: string;
    kind: "quest_status_is" | "clue_present" | "decision_present" | "open_thread_present";
    ref: string;
    status?: QuestStatus;
  }
): CanonicalRequirementResult {
  if (!state) return { status: "missing", requirement_id: requirement.requirement_id, reason: "canonical_state_missing" };
  const collection: CollectionName =
    requirement.kind === "quest_status_is" ? "quests" :
    requirement.kind === "clue_present" ? "clues" :
    requirement.kind === "decision_present" ? "decisions" : "open_threads";
  const records = state.collections[collection];
  if (records === null) return { status: "missing", requirement_id: requirement.requirement_id, reason: "canonical_collection_missing" };
  const found = records.find(item => item.ref === requirement.ref);
  if (!found) return { status: "missing", requirement_id: requirement.requirement_id, reason: "canonical_record_missing" };
  if (requirement.kind === "quest_status_is" && found.status !== requirement.status) {
    return { status: "missing", requirement_id: requirement.requirement_id, reason: "canonical_value_mismatch" };
  }
  return { status: "matched", requirement_id: requirement.requirement_id, collection, ref: requirement.ref };
}
