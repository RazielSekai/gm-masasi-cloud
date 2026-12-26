// Pure V5 initiative validation and grouping.
// Receipt creation/verification remains owned by S-02. This module never rolls,
// invents an actor score, or silently resolves a genuine 5e initiative tie.

export interface VerifiedInitiativeEntry {
  actor_id: string;
  actor_type: "player" | "npc";
  display_name: string;
  initiative_total: number;
  natural: number;
  dex_score: number;
  dex_modifier: number;
  receipt_id: string;
}

export interface InitiativeBand {
  initiative_total: number;
  dex_score: number;
  entries: VerifiedInitiativeEntry[];
  tie_resolution: "none" | "players_decide" | "gm_decides";
}

export type InitiativeResolution =
  | { status: "blocked"; error_code: string }
  | {
      status: "ready" | "awaiting_tiebreak";
      bands: InitiativeBand[];
      unresolved_ties: InitiativeBand[];
      entry_count: number;
    };

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ACTOR_RE = /^npc:[a-z0-9][a-z0-9_-]{1,78}$/;

function integer(value: unknown, min: number, max: number): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= min && value <= max;
}

function validateEntries(
  rows: unknown,
  expectedIds: string[],
  actorType: "player" | "npc",
): VerifiedInitiativeEntry[] | null {
  if (!Array.isArray(rows) || rows.length !== expectedIds.length) return null;
  const expected = new Set(expectedIds);
  if (expected.size !== expectedIds.length) return null;
  const seen = new Set<string>();
  const output: VerifiedInitiativeEntry[] = [];
  for (const raw of rows) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
    const row = raw as Record<string, unknown>;
    const id = actorType === "player" ? row.member_id : row.actor_id;
    const dex = row.dex_score;
    const modifier = actorType === "player" ? row.dex_modifier : row.dex_modifier;
    const natural = row.natural;
    const total = row.initiative_total;
    if (typeof id !== "string" || !expected.has(id) || seen.has(id) ||
        !integer(natural, 1, 20) || !integer(dex, 1, actorType === "player" ? 20 : 30) ||
        !integer(modifier, -5, 10) || modifier !== Math.floor((dex - 10) / 2) ||
        !integer(total, -4, 30) || total !== natural + modifier ||
        typeof row.receipt_id !== "string" || !UUID_RE.test(row.receipt_id)) return null;
    if (actorType === "npc" && !ACTOR_RE.test(id)) return null;
    seen.add(id);
    output.push({
      actor_id: id,
      actor_type: actorType,
      display_name: typeof row.display_name === "string" ? row.display_name.slice(0, 100) : id,
      initiative_total: total,
      natural,
      dex_score: dex,
      dex_modifier: modifier,
      receipt_id: row.receipt_id,
    });
  }
  return seen.size === expected.size ? output : null;
}

export function resolveVerifiedInitiative(input: {
  expectedPlayerIds: string[];
  expectedNpcActorIds: string[];
  playerReceipts: unknown;
  npcReceipts: unknown;
}): InitiativeResolution {
  if (!Array.isArray(input.expectedPlayerIds) || !Array.isArray(input.expectedNpcActorIds) ||
      input.expectedPlayerIds.length > 8 || input.expectedNpcActorIds.length > 8 ||
      input.expectedPlayerIds.some((id) => typeof id !== "string" || !UUID_RE.test(id)) ||
      input.expectedNpcActorIds.some((id) => typeof id !== "string" || !ACTOR_RE.test(id)) ||
      new Set(input.expectedPlayerIds).size !== input.expectedPlayerIds.length ||
      new Set(input.expectedNpcActorIds).size !== input.expectedNpcActorIds.length) {
    return { status: "blocked", error_code: "INITIATIVE_EXPECTED_ROSTER_INVALID" };
  }
  const players = validateEntries(input.playerReceipts, input.expectedPlayerIds, "player");
  if (!players) return { status: "blocked", error_code: "INITIATIVE_PLAYER_RECEIPTS_INVALID" };
  const npcs = validateEntries(input.npcReceipts, input.expectedNpcActorIds, "npc");
  if (!npcs) return { status: "blocked", error_code: "INITIATIVE_NPC_RECEIPTS_INVALID" };

  const byKey = new Map<string, VerifiedInitiativeEntry[]>();
  for (const entry of [...players, ...npcs]) {
    const key = entry.initiative_total + ":" + entry.dex_score;
    const band = byKey.get(key) ?? [];
    band.push(entry);
    byKey.set(key, band);
  }
  const bands = [...byKey.entries()]
    .map(([key, entries]) => {
      const [total, dex] = key.split(":").map(Number);
      const tieResolution = entries.length < 2
        ? "none" as const
        : entries.some((entry) => entry.actor_type === "npc")
        ? "gm_decides" as const
        : "players_decide" as const;
      return {
        initiative_total: total,
        dex_score: dex,
        entries,
        tie_resolution: tieResolution,
      };
    })
    .sort((a, b) => b.initiative_total - a.initiative_total || b.dex_score - a.dex_score);
  const unresolved = bands.filter((band) => band.tie_resolution !== "none");
  return {
    status: unresolved.length ? "awaiting_tiebreak" : "ready",
    bands,
    unresolved_ties: unresolved,
    entry_count: players.length + npcs.length,
  };
}
