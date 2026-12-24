import test from "node:test";
import assert from "node:assert/strict";
import {
  buildNpcPersonalityDraftInput,
  getNpcPersonalityProfile,
  normalizeNpcPersonalityProfile,
  projectNpcPersonalityForPlanner,
  projectNpcPublicMemoryRecord,
  shouldCreateNpcPersonalityProfile,
} from "./npc-personality.ts";

const profile = {
  version: 1,
  npc_id: "npc:deneme-tuccari",
  status: "provisional",
  temperament: ["proud", "calculating"],
  moral_style: ["self_serving", "pragmatic"],
  social_strategy: ["transactional", "manipulative"],
  conflict_response: ["bargain", "deceive"],
  deception_tendency: "situational",
  empathy_scope: "selective",
  primary_drive: "servetini ve etkisini artırmak",
  secondary_drive: "zayıf görünmemek",
  fears: ["denetimi kaybetmek"],
  vulnerabilities: ["kibir"],
  boundaries: ["kendi hayatını önemsiz bir kazanç için tehlikeye atmaz"],
  voice: { register: "resmî ama küçümseyici", rhythm: "ölçülü ve kısa" },
  confidence: "medium",
  evidence: {
    observed: ["Hancıya selam vermeden masaya oturdu."],
    inferred: ["Statüye önem verdiği düşünülüyor."],
    unknown: ["Gerçek servetinin kaynağı bilinmiyor."],
  },
  revision: 1,
};

test("validates a canonical personality profile and rejects an NPC identity mismatch", () => {
  assert.deepEqual(normalizeNpcPersonalityProfile(profile, "npc:deneme-tuccari"), profile);
  assert.equal(normalizeNpcPersonalityProfile(profile, "npc:another-person"), null);
});

test("rejects extra fields, unsupported traits, oversized notes, and oversized total profiles", () => {
  assert.equal(normalizeNpcPersonalityProfile({ ...profile, private_secret: "leak" }), null);
  assert.equal(normalizeNpcPersonalityProfile({ ...profile, temperament: ["omnipotent"] }), null);
  assert.equal(normalizeNpcPersonalityProfile({ ...profile, primary_drive: "x".repeat(121) }), null);
  assert.equal(normalizeNpcPersonalityProfile({ ...profile, revision: 0 }), null);
  const oversized = {
    ...profile,
    primary_drive: "p".repeat(120),
    secondary_drive: "s".repeat(120),
    fears: ["a".repeat(90), "b".repeat(90), "c".repeat(90)],
    vulnerabilities: ["d".repeat(90), "e".repeat(90), "f".repeat(90)],
    boundaries: ["g".repeat(100), "h".repeat(100), "i".repeat(100), "j".repeat(100)],
    evidence: {
      observed: ["k".repeat(160), "l".repeat(160), "m".repeat(160), "n".repeat(160)],
      inferred: ["o".repeat(160), "q".repeat(160), "r".repeat(160), "t".repeat(160)],
      unknown: ["u".repeat(120), "v".repeat(120), "w".repeat(120), "x".repeat(120)],
    },
  };
  assert.ok(JSON.stringify(oversized).length > 1_400);
  assert.equal(normalizeNpcPersonalityProfile(oversized), null);
});

test("extracts a profile from the read-only Gateway memory profile", () => {
  const npc = {
    npc_id: "npc:deneme-tuccari",
    profile: { memory_profile: { personality_profile_v1: profile } },
  };
  assert.deepEqual(getNpcPersonalityProfile(npc), profile);
  assert.equal(projectNpcPersonalityForPlanner(profile).evidence, undefined);
});

test("does not create a profile for anonymous crowd members or an NPC that already has one", () => {
  assert.equal(shouldCreateNpcPersonalityProfile({ name: "Bir nöbetçi", npc_id: "npc:bir-nobetci", in_scene: true }), false);
  assert.equal(shouldCreateNpcPersonalityProfile({
    name: "Deneme Tüccarı", npc_id: "npc:deneme-tuccari", in_scene: true,
    role: "Tüccar", personality_profile_v1: profile,
  }), false);
});

test("creates a bounded draft input only for a named, consequential NPC", () => {
  const npc = {
    name: "Deneme Tüccarı",
    npc_id: "npc:deneme-tuccari",
    role: "Tüccar",
    current_state: { in_scene: true, facts: ["Hanın hesabını peşin kapattı."] },
    profile: { quotes: ["Önce fiyatı konuşalım."] },
    private_agenda: "NEVER_COPY_THIS_PRIVATE_AGENDA",
  };
  assert.equal(shouldCreateNpcPersonalityProfile(npc), true);
  const input = buildNpcPersonalityDraftInput(npc, "Hanın ana salonu.");
  assert.equal(input.name, "Deneme Tüccarı");
  assert.deepEqual(input.observed_facts, ["Hanın hesabını peşin kapattı."]);
  assert.equal(JSON.stringify(input).includes("NEVER_COPY_THIS_PRIVATE_AGENDA"), false);
  assert.ok(JSON.stringify(input).length < 1_600);
});

test("never exposes the stable private profile at direct or nested public NPC projection paths", () => {
  const original = {
    key: "npc:deneme-tuccari",
    name: "Deneme Tüccarı",
    personality: "Kibirli",
    personality_profile_v1: profile,
    memory_profile: { role: "Tüccar", personality_profile_v1: profile },
    profile: {
      summary: "Kervan tüccarı",
      personality_profile_v1: profile,
      memory_profile: { personality: "Kibirli", personality_profile_v1: profile },
    },
    status: "Hanın içinde",
  };
  const projected = projectNpcPublicMemoryRecord(original);
  assert.equal(projected.personality, "Kibirli");
  assert.equal(projected.personality_profile_v1, undefined);
  assert.equal(projected.memory_profile.personality_profile_v1, undefined);
  assert.equal(projected.profile.personality_profile_v1, undefined);
  assert.equal(projected.profile.memory_profile.personality_profile_v1, undefined);
  assert.equal(projected.profile.memory_profile.personality, "Kibirli");
  assert.equal(original.personality_profile_v1, profile);
  assert.equal(original.memory_profile.personality_profile_v1, profile);
  assert.equal(original.profile.memory_profile.personality_profile_v1, profile);
});
