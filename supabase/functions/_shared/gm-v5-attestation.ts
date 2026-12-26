import { canonicalizeJcs } from "./gm-v5-canonical.ts";

export type AttestationAlgorithm = "EdDSA" | "ES256";
export type TrustedKeyStatus = "active" | "overlap" | "revoked" | "retired";

export interface RuntimeAttestationClaims {
  protocol: "GM_RUNTIME_ATTESTATION_V1";
  iss: string;
  sub: string;
  aud: string;
  capabilities: string[];
  policy_version: string;
  scope_digest: string;
  command_id: string;
  operation_id: string;
  request_digest: string;
  actor_id: string;
  command_type: string;
  iat: number;
  exp: number;
  jti: string;
  kid: string;
  alg: AttestationAlgorithm;
}

export interface RuntimeAttestation {
  scheme: AttestationAlgorithm;
  key_id: string;
  claims: RuntimeAttestationClaims;
  signature: string;
}

export interface RuntimeSigningConfig {
  algorithm?: string;
  keyId?: string;
  privateJwk?: JsonWebKey;
  issuer: string;
  subject: string;
  audience: string;
  policyVersion: string;
  capabilities: string[];
  scopeDigest: string;
  commandId: string;
  operationId: string;
  requestDigest: string;
  actorId: string;
  commandType: string;
  ttlSeconds?: number;
}

export interface TrustedRuntimeKey {
  keyId: string;
  algorithm: AttestationAlgorithm;
  status: TrustedKeyStatus;
  publicJwk: JsonWebKey;
  notBeforeMs?: number | null;
  notAfterMs?: number | null;
}

export interface AttestationExpectation {
  audience: string;
  scopeDigest: string;
  commandId: string;
  operationId: string;
  requestDigest: string;
  actorId: string;
  commandType: string;
  requiredCapability: string;
}

export class AttestationError extends Error {
  readonly code: string;
  constructor(code: string) {
    super(code);
    this.name = "AttestationError";
    this.code = code;
  }
}

const MAX_TTL_SECONDS = 120;
const DEFAULT_CLOCK_SKEW_MS = 30_000;
const DIGEST_RE = /^sha256:[0-9a-f]{64}$/;

function algorithmName(algorithm: AttestationAlgorithm): AlgorithmIdentifier | EcKeyImportParams {
  if (algorithm === "EdDSA") return { name: "Ed25519" };
  if (algorithm === "ES256") return { name: "ECDSA", namedCurve: "P-256" };
  throw new AttestationError("ATTESTATION_ALGORITHM_UNSUPPORTED");
}

function signingParameters(algorithm: AttestationAlgorithm): AlgorithmIdentifier | EcdsaParams {
  if (algorithm === "EdDSA") return { name: "Ed25519" };
  if (algorithm === "ES256") return { name: "ECDSA", hash: "SHA-256" };
  throw new AttestationError("ATTESTATION_ALGORITHM_UNSUPPORTED");
}

function toBase64Url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function fromBase64Url(value: string): Uint8Array {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) throw new AttestationError("ATTESTATION_SIGNATURE_FORMAT_INVALID");
  const base64 = value.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - value.length % 4) % 4);
  let binary: string;
  try {
    binary = atob(base64);
  } catch {
    throw new AttestationError("ATTESTATION_SIGNATURE_FORMAT_INVALID");
  }
  return Uint8Array.from(binary, (char) => char.charCodeAt(0));
}

function assertCanonicalCapabilities(capabilities: string[]): void {
  if (!Array.isArray(capabilities) || capabilities.length < 1 || capabilities.length > 32) {
    throw new AttestationError("ATTESTATION_CAPABILITIES_INVALID");
  }
  let previous: string | undefined;
  for (const capability of capabilities) {
    if (typeof capability !== "string" || !/^[\x20-\x7e]{1,120}$/.test(capability)) {
      throw new AttestationError("ATTESTATION_CAPABILITIES_INVALID");
    }
    if (previous !== undefined && previous >= capability) {
      throw new AttestationError("ATTESTATION_CAPABILITIES_NOT_CANONICAL");
    }
    previous = capability;
  }
}

function validateDigest(value: string): void {
  if (!DIGEST_RE.test(value)) throw new AttestationError("ATTESTATION_DIGEST_INVALID");
}

function validateJwkForAlgorithm(jwk: JsonWebKey, algorithm: AttestationAlgorithm, privateKey: boolean): void {
  if (!jwk || typeof jwk !== "object") throw new AttestationError("ATTESTATION_JWK_MISSING");
  if (algorithm === "EdDSA" && (jwk.kty !== "OKP" || jwk.crv !== "Ed25519")) {
    throw new AttestationError("ATTESTATION_JWK_ALGORITHM_MISMATCH");
  }
  if (algorithm === "ES256" && (jwk.kty !== "EC" || jwk.crv !== "P-256")) {
    throw new AttestationError("ATTESTATION_JWK_ALGORITHM_MISMATCH");
  }
  if (privateKey && typeof jwk.d !== "string") {
    throw new AttestationError("ATTESTATION_PRIVATE_KEY_REQUIRED");
  }
  if (!privateKey && typeof jwk.d === "string") {
    throw new AttestationError("ATTESTATION_PUBLIC_KEY_REQUIRED");
  }
}

function canonicalClaimsBytes(claims: RuntimeAttestationClaims): Uint8Array {
  return new TextEncoder().encode(canonicalizeJcs(claims));
}

/**
 * Signs only when an algorithm is explicitly configured. No default algorithm is selected.
 * This module is a candidate implementation, not evidence of a deployed Supabase Edge runtime.
 */
export async function signRuntimeAttestation(
  config: RuntimeSigningConfig,
  options: { nowMs?: number; randomUUID?: () => string; cryptoProvider?: Crypto } = {},
): Promise<RuntimeAttestation> {
  const algorithm = config.algorithm;
  if (algorithm !== "EdDSA" && algorithm !== "ES256") {
    throw new AttestationError("ATTESTATION_ALGORITHM_NOT_CONFIGURED");
  }
  if (!config.keyId || !config.privateJwk) throw new AttestationError("ATTESTATION_SIGNING_KEY_NOT_CONFIGURED");
  validateJwkForAlgorithm(config.privateJwk, algorithm, true);
  validateDigest(config.scopeDigest);
  validateDigest(config.requestDigest);
  assertCanonicalCapabilities(config.capabilities);

  const ttl = config.ttlSeconds ?? 60;
  if (!Number.isInteger(ttl) || ttl < 1 || ttl > MAX_TTL_SECONDS) {
    throw new AttestationError("ATTESTATION_TTL_INVALID");
  }

  const cryptoProvider = options.cryptoProvider ?? crypto;
  const nowSeconds = Math.floor((options.nowMs ?? Date.now()) / 1000);
  const claims: RuntimeAttestationClaims = {
    protocol: "GM_RUNTIME_ATTESTATION_V1",
    iss: config.issuer,
    sub: config.subject,
    aud: config.audience,
    capabilities: [...config.capabilities],
    policy_version: config.policyVersion,
    scope_digest: config.scopeDigest,
    command_id: config.commandId,
    operation_id: config.operationId,
    request_digest: config.requestDigest,
    actor_id: config.actorId,
    command_type: config.commandType,
    iat: nowSeconds,
    exp: nowSeconds + ttl,
    jti: (options.randomUUID ?? (() => cryptoProvider.randomUUID()))(),
    kid: config.keyId,
    alg: algorithm,
  };

  const privateKey = await cryptoProvider.subtle.importKey(
    "jwk",
    config.privateJwk,
    algorithmName(algorithm),
    false,
    ["sign"],
  );
  const signature = await cryptoProvider.subtle.sign(
    signingParameters(algorithm),
    privateKey,
    canonicalClaimsBytes(claims) as unknown as BufferSource,
  );

  return {
    scheme: algorithm,
    key_id: config.keyId,
    claims,
    signature: toBase64Url(new Uint8Array(signature)),
  };
}

export async function verifyRuntimeAttestation(
  attestation: RuntimeAttestation,
  registry: TrustedRuntimeKey[],
  expected: AttestationExpectation,
  options: { nowMs?: number; clockSkewMs?: number; maxTtlSeconds?: number; cryptoProvider?: Crypto } = {},
): Promise<RuntimeAttestationClaims> {
  if (!attestation || typeof attestation !== "object" || !attestation.claims) {
    throw new AttestationError("ATTESTATION_MISSING");
  }
  const claims = attestation.claims;
  if (claims.protocol !== "GM_RUNTIME_ATTESTATION_V1") throw new AttestationError("ATTESTATION_PROTOCOL_INVALID");
  if (attestation.key_id !== claims.kid || attestation.scheme !== claims.alg) {
    throw new AttestationError("ATTESTATION_KEY_HEADER_MISMATCH");
  }
  if (claims.alg !== "EdDSA" && claims.alg !== "ES256") {
    throw new AttestationError("ATTESTATION_ALGORITHM_UNSUPPORTED");
  }
  assertCanonicalCapabilities(claims.capabilities);
  validateDigest(claims.scope_digest);
  validateDigest(claims.request_digest);

  const entry = registry.find((item) => item.keyId === claims.kid);
  if (!entry) throw new AttestationError("ATTESTATION_KEY_UNKNOWN");
  if (entry.status === "revoked") throw new AttestationError("ATTESTATION_KEY_REVOKED");
  if (entry.status === "retired") throw new AttestationError("ATTESTATION_KEY_RETIRED");
  if (entry.status !== "active" && entry.status !== "overlap") {
    throw new AttestationError("ATTESTATION_KEY_STATUS_INVALID");
  }
  if (entry.algorithm !== claims.alg) throw new AttestationError("ATTESTATION_KEY_ALGORITHM_MISMATCH");
  validateJwkForAlgorithm(entry.publicJwk, entry.algorithm, false);

  const nowMs = options.nowMs ?? Date.now();
  const skew = options.clockSkewMs ?? DEFAULT_CLOCK_SKEW_MS;
  const maxTtl = options.maxTtlSeconds ?? MAX_TTL_SECONDS;
  if (!Number.isFinite(nowMs) || !Number.isInteger(skew) || skew < 0 || skew > 120_000) {
    throw new AttestationError("ATTESTATION_CLOCK_CONFIG_INVALID");
  }
  if (!Number.isInteger(claims.iat) || !Number.isInteger(claims.exp) || claims.exp <= claims.iat ||
      claims.exp - claims.iat > maxTtl) {
    throw new AttestationError("ATTESTATION_VALIDITY_INTERVAL_INVALID");
  }
  const nowSeconds = Math.floor(nowMs / 1000);
  const skewSeconds = Math.ceil(skew / 1000);
  if (claims.iat > nowSeconds + skewSeconds || claims.exp < nowSeconds - skewSeconds) {
    throw new AttestationError("ATTESTATION_EXPIRED_OR_NOT_YET_VALID");
  }
  if (entry.notBeforeMs != null && claims.iat * 1000 < entry.notBeforeMs - skew) {
    throw new AttestationError("ATTESTATION_KEY_NOT_YET_VALID");
  }
  if (entry.notAfterMs != null && claims.exp * 1000 > entry.notAfterMs + skew) {
    throw new AttestationError("ATTESTATION_KEY_EXPIRED");
  }
  if (claims.aud !== expected.audience) throw new AttestationError("ATTESTATION_AUDIENCE_MISMATCH");
  if (claims.scope_digest !== expected.scopeDigest) throw new AttestationError("ATTESTATION_SCOPE_MISMATCH");
  if (claims.command_id !== expected.commandId || claims.operation_id !== expected.operationId) {
    throw new AttestationError("ATTESTATION_COMMAND_IDENTITY_MISMATCH");
  }
  if (claims.request_digest !== expected.requestDigest) throw new AttestationError("ATTESTATION_DIGEST_MISMATCH");
  if (claims.actor_id !== expected.actorId || claims.command_type !== expected.commandType) {
    throw new AttestationError("ATTESTATION_ACTOR_OR_COMMAND_MISMATCH");
  }
  if (!claims.capabilities.includes(expected.requiredCapability)) {
    throw new AttestationError("ATTESTATION_CAPABILITY_MISSING");
  }
  if (!claims.iss || !claims.sub || !claims.policy_version || !claims.jti) {
    throw new AttestationError("ATTESTATION_CLAIMS_INCOMPLETE");
  }

  const cryptoProvider = options.cryptoProvider ?? crypto;
  const publicKey = await cryptoProvider.subtle.importKey(
    "jwk",
    entry.publicJwk,
    algorithmName(entry.algorithm),
    false,
    ["verify"],
  );
  let signatureBytes: Uint8Array;
  try {
    signatureBytes = fromBase64Url(attestation.signature);
  } catch {
    throw new AttestationError("ATTESTATION_SIGNATURE_FORMAT_INVALID");
  }
  const valid = await cryptoProvider.subtle.verify(
    signingParameters(entry.algorithm),
    publicKey,
    signatureBytes as unknown as BufferSource,
    canonicalClaimsBytes(claims) as unknown as BufferSource,
  );
  if (!valid) throw new AttestationError("ATTESTATION_SIGNATURE_INVALID");
  return claims;
}
