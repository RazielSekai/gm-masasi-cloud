import { resolveVerifiedInitiative } from "./gm-v5-initiative-resolver.ts";

const P1 = "10000000-0000-4000-8000-000000000001";
const P2 = "10000000-0000-4000-8000-000000000002";
const R1 = "20000000-0000-4000-8000-000000000001";
const R2 = "20000000-0000-4000-8000-000000000002";
const N1 = "npc:goblin-scout";
const N2 = "npc:bandit";

function player(member_id: string, total: number, dex_score: number, natural: number, receipt_id: string) {
  return { member_id, initiative_total: total, dex_score, dex_modifier: Math.floor((dex_score - 10) / 2), natural, receipt_id };
}
function npc(actor_id: string, total: number, dex_score: number, natural: number, receipt_id: string) {
  return { actor_id, initiative_total: total, dex_score, dex_modifier: Math.floor((dex_score - 10) / 2), natural, receipt_id };
}

Deno.test("verified player and NPC receipts produce descending total then DEX bands", () => {
  const result = resolveVerifiedInitiative({
    expectedPlayerIds: [P1, P2],
    expectedNpcActorIds: [N1],
    playerReceipts: [player(P1, 18, 14, 16, R1), player(P2, 12, 10, 12, R2)],
    npcReceipts: [npc(N1, 15, 14, 13, "30000000-0000-4000-8000-000000000001")],
  });
  if (result.status !== "ready" || result.entry_count !== 3 ||
      result.bands[0].initiative_total !== 18 ||
      result.bands[1].initiative_total !== 15 ||
      result.bands[2].initiative_total !== 12) {
    throw new Error("Initiative bands were not correctly ordered: " + JSON.stringify(result));
  }
});

Deno.test("player-only ties require player agreement; any NPC in a tie requires GM decision", () => {
  const playerTie = resolveVerifiedInitiative({
    expectedPlayerIds: [P1, P2],
    expectedNpcActorIds: [],
    playerReceipts: [player(P1, 15, 14, 13, R1), player(P2, 15, 14, 13, R2)],
    npcReceipts: [],
  });
  if (playerTie.status !== "awaiting_tiebreak" ||
      playerTie.unresolved_ties[0]?.tie_resolution !== "players_decide") {
    throw new Error("Player tie was not delegated to players");
  }

  const mixedTie = resolveVerifiedInitiative({
    expectedPlayerIds: [P1],
    expectedNpcActorIds: [N1],
    playerReceipts: [player(P1, 15, 14, 13, R1)],
    npcReceipts: [npc(N1, 15, 14, 13, "30000000-0000-4000-8000-000000000001")],
  });
  if (mixedTie.status !== "awaiting_tiebreak" ||
      mixedTie.unresolved_ties[0]?.tie_resolution !== "gm_decides") {
    throw new Error("Player-NPC tie was not delegated to GM");
  }
});

Deno.test("incomplete, duplicate and arithmetically inconsistent receipts block initiative", () => {
  const base = {
    expectedPlayerIds: [P1, P2],
    expectedNpcActorIds: [N1],
    playerReceipts: [player(P1, 18, 14, 16, R1), player(P2, 12, 10, 12, R2)],
    npcReceipts: [npc(N1, 15, 14, 13, "30000000-0000-4000-8000-000000000001")],
  };
  const cases = [
    { ...base, playerReceipts: base.playerReceipts.slice(0, 1) },
    { ...base, playerReceipts: [base.playerReceipts[0], base.playerReceipts[0]] },
    { ...base, npcReceipts: [{ ...base.npcReceipts[0], initiative_total: 16 }] },
    { ...base, npcReceipts: [{ ...base.npcReceipts[0], dex_modifier: 1 }] },
    { ...base, npcReceipts: [{ ...base.npcReceipts[0], actor_id: "npc:other" }] },
  ];
  for (const input of cases) {
    const result = resolveVerifiedInitiative(input);
    if (result.status !== "blocked") throw new Error("Invalid receipt set was accepted: " + JSON.stringify(input));
  }
});

Deno.test("empty NPC roster needs no NPC receipt and does not block", () => {
  const result = resolveVerifiedInitiative({
    expectedPlayerIds: [P1],
    expectedNpcActorIds: [],
    playerReceipts: [player(P1, 15, 14, 13, R1)],
    npcReceipts: [],
  });
  if (result.status !== "ready" || result.entry_count !== 1) {
    throw new Error("No-NPC encounter was blocked");
  }
});
