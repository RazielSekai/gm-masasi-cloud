import {
  AttestationError,
  signRuntimeAttestation,
  verifyRuntimeAttestation,
  type AttestationAlgorithm,
  type RuntimeSigningConfig,
  type TrustedRuntimeKey,
} from "../../supabase/functions/_shared/gm-v5-attestation.ts";
import { digestJcs } from "../../supabase/functions/_shared/gm-v5-canonical.ts";

const nowMs = 1_798_000_000_000;
const scope = {
  scope_type: "room",
  world_id: "world-01",
  campaign_id: "campaign-01",
  room_id: "room-01",
};

async function makeKeyPair(algorithm: AttestationAlgorithm) {
  const keyAlgorithm: AlgorithmIdentifier | EcKeyGenParams = algorithm === "ES256"
    ? { name: "ECDSA", namedCurve: "P-256" }
    : { name: "Ed25519" };
  const pair = await crypto.subtle.generateKey(keyAlgorithm, true, ["sign", "verify"]);
  const privateJwk = await crypto.subtle.exportKey("jwk", pair.privateKey);
  const publicJwk = await crypto.subtle.exportKey("jwk", pair.publicKey);
  return { privateJwk, publicJwk };
}

function config(algorithm: string, privateJwk?: JsonWebKey): RuntimeSigningConfig {
  return {
    algorithm,
    keyId: "runtime-key-01",
    privateJwk,
    issuer: "gm-runtime",
    subject: "user:gm-01",
    audience: "owner-api:combat",
    policyVersion: "authz-v1",
    capabilities: ["combat.encounter.create", "combat.encounter.query"],
    scopeDigest: "sha256:1111111111111111111111111111111111111111111111111111111111111111",
    commandId: "30000000-0000-4000-8000-000000000001",
    operationId: "40000000-0000-4000-8000-000000000001",
    requestDigest: "sha256:2222222222222222222222222222222222222222222222222222222222222222",
    actorId: "gm:00000000-0000-4000-8000-000000000001",
    commandType: "combat.create_encounter",
    ttlSeconds: 60,
  };
}

function expected() {
  return {
    audience: "owner-api:combat",
    scopeDigest: "sha256:1111111111111111111111111111111111111111111111111111111111111111",
    commandId: "30000000-0000-4000-8000-000000000001",
    operationId: "40000000-0000-4000-8000-000000000001",
    requestDigest: "sha256:2222222222222222222222222222222222222222222222222222222222222222",
    actorId: "gm:00000000-0000-4000-8000-000000000001",
    commandType: "combat.create_encounter",
    requiredCapability: "combat.encounter.create",
  };
}

async function signedCandidate(algorithm: AttestationAlgorithm) {
  const pair = await makeKeyPair(algorithm);
  const input = config(algorithm, pair.privateJwk);
  const attestation = await signRuntimeAttestation(input, { nowMs, randomUUID: () => "jti-core-01a-1" });
  const key: TrustedRuntimeKey = {
    keyId: "runtime-key-01",
    algorithm,
    status: "active",
    publicJwk: pair.publicJwk,
    notBeforeMs: nowMs - 60_000,
    notAfterMs: nowMs + 10 * 60_000,
  };
  return { attestation, key, input };
}

for (const algorithm of ["ES256", "EdDSA"] as const) {
  Deno.test("Runtime attestation sign/verify candidate: " + algorithm, async () => {
    const { attestation, key } = await signedCandidate(algorithm);
    const verified = await verifyRuntimeAttestation(attestation, [key], expected(), { nowMs });
    if (verified.alg !== algorithm) throw new Error("verified algorithm did not match");
    if (verified.kid !== "runtime-key-01") throw new Error("key id did not match");
  });
}

Deno.test("Runtime refuses to sign when no target algorithm is explicitly configured", async () => {
  const pair = await makeKeyPair("ES256");
  let caught = false;
  try {
    await signRuntimeAttestation(config("", pair.privateJwk), { nowMs });
  } catch (error) {
    caught = error instanceof AttestationError && error.code === "ATTESTATION_ALGORITHM_NOT_CONFIGURED";
  }
  if (!caught) throw new Error("missing algorithm was not rejected");
});

Deno.test("Owner verifier rejects revoked and retired keys immediately", async () => {
  const { attestation, key } = await signedCandidate("ES256");
  for (const status of ["revoked", "retired"] as const) {
    let caught = false;
    try {
      await verifyRuntimeAttestation(attestation, [{ ...key, status }], expected(), { nowMs });
    } catch (error) {
      caught = error instanceof AttestationError &&
        error.code === (status === "revoked" ? "ATTESTATION_KEY_REVOKED" : "ATTESTATION_KEY_RETIRED");
    }
    if (!caught) throw new Error("key status " + status + " was not rejected");
  }
});

Deno.test("Owner verifier binds audience, scope, command, operation, actor, capability and digest", async () => {
  const { attestation, key } = await signedCandidate("ES256");
  const mismatches = [
    { ...expected(), audience: "owner-api:world" },
    { ...expected(), scopeDigest: "sha256:" + "3".repeat(64) },
    { ...expected(), commandId: "30000000-0000-4000-8000-000000000099" },
    { ...expected(), operationId: "40000000-0000-4000-8000-000000000099" },
    { ...expected(), actorId: "gm:other" },
    { ...expected(), commandType: "combat.apply_damage" },
    { ...expected(), requiredCapability: "combat.apply_damage" },
    { ...expected(), requestDigest: "sha256:" + "4".repeat(64) },
  ];
  for (const mismatch of mismatches) {
    let caught = false;
    try {
      await verifyRuntimeAttestation(attestation, [key], mismatch, { nowMs });
    } catch (error) {
      caught = error instanceof AttestationError;
    }
    if (!caught) throw new Error("an attestation binding mismatch was accepted");
  }
});

Deno.test("Owner verifier rejects expired attestations and invalid signature bytes", async () => {
  const { attestation, key } = await signedCandidate("ES256");
  let expired = false;
  try {
    await verifyRuntimeAttestation(attestation, [key], expected(), { nowMs: nowMs + 120_000 });
  } catch (error) {
    expired = error instanceof AttestationError && error.code === "ATTESTATION_EXPIRED_OR_NOT_YET_VALID";
  }
  if (!expired) throw new Error("expired attestation was accepted");

  let tampered = false;
  try {
    await verifyRuntimeAttestation({ ...attestation, signature: attestation.signature.slice(0, -2) + "AA" }, [key], expected(), { nowMs });
  } catch (error) {
    tampered = error instanceof AttestationError;
  }
  if (!tampered) throw new Error("tampered signature was accepted");
});

Deno.test("Scope digest uses the canonical room/world/campaign tuple", async () => {
  const digest = await digestJcs(scope);
  if (!digest.startsWith("sha256:") || digest.length !== 71) throw new Error("scope digest format invalid");
});
