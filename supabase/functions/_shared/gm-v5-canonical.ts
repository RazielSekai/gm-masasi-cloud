const encoder = new TextEncoder();

function assertValidUnicode(value: string, label: string): void {
  for (let i = 0; i < value.length; i += 1) {
    const unit = value.charCodeAt(i);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      const next = value.charCodeAt(i + 1);
      if (!(next >= 0xdc00 && next <= 0xdfff)) {
        throw new TypeError(label + " contains an unpaired high surrogate.");
      }
      i += 1;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      throw new TypeError(label + " contains an unpaired low surrogate.");
    }
  }
}

function isPlainObject(value: object): boolean {
  const prototype = Object.getPrototypeOf(value);
  return prototype === Object.prototype || prototype === null;
}

function quoteString(value: string): string {
  assertValidUnicode(value, "String");
  return JSON.stringify(value);
}

function canonicalizeValue(value: unknown, path: string, seen: Set<object>): string {
  if (value === null) return "null";
  if (typeof value === "string") return quoteString(value);
  if (typeof value === "boolean") return value ? "true" : "false";

  if (typeof value === "number") {
    if (!Number.isFinite(value)) throw new TypeError(path + " contains a non-finite number.");
    return JSON.stringify(value);
  }

  if (typeof value !== "object") {
    throw new TypeError(path + " is not an I-JSON value.");
  }

  if (seen.has(value)) throw new TypeError(path + " contains a circular reference.");
  seen.add(value);
  try {
    if (Array.isArray(value)) {
      if (Object.getOwnPropertySymbols(value).length > 0) {
        throw new TypeError(path + " contains symbol properties.");
      }
      const ownKeys = Object.keys(value);
      if (ownKeys.length !== value.length || ownKeys.some((key) => !/^(0|[1-9]\\d*)$/.test(key) || Number(key) >= value.length)) {
        throw new TypeError(path + " must be a dense JSON array without extra properties.");
      }
      const entries: string[] = [];
      for (let index = 0; index < value.length; index += 1) {
        if (!Object.prototype.hasOwnProperty.call(value, index)) {
          throw new TypeError(path + " must not contain sparse array slots.");
        }
        entries.push(canonicalizeValue(value[index], path + "[" + index + "]", seen));
      }
      return "[" + entries.join(",") + "]";
    }
    if (!isPlainObject(value)) throw new TypeError(path + " must be a plain JSON object.");
    if (Object.getOwnPropertySymbols(value).length > 0) {
      throw new TypeError(path + " contains symbol properties.");
    }

    const record = value as Record<string, unknown>;
    const keys = Object.keys(record).sort();
    const fields = keys.map((key) => {
      assertValidUnicode(key, path + " key");
      const descriptor = Object.getOwnPropertyDescriptor(record, key);
      if (!descriptor || !("value" in descriptor) || !descriptor.enumerable) {
        throw new TypeError(path + "." + key + " must be a plain data property.");
      }
      return quoteString(key) + ":" + canonicalizeValue(descriptor.value, path + "." + key, seen);
    });
    return "{" + fields.join(",") + "}";
  } finally {
    seen.delete(value);
  }
}

/** RFC 8785 JSON Canonicalization Scheme for already-parsed I-JSON values. */
export function canonicalizeJcs(value: unknown): string {
  return canonicalizeValue(value, "$", new Set<object>());
}

/** Parse JSON while rejecting duplicate object member names before JSON.parse can discard them. */
export function parseJsonStrict(source: string): unknown {
  if (typeof source !== "string") throw new TypeError("JSON source must be a string.");
  const text = source.charCodeAt(0) === 0xfeff ? source.slice(1) : source;
  let cursor = 0;

  const fail = (message: string): never => {
    throw new SyntaxError(message + " at JSON offset " + cursor + ".");
  };
  const skipWhitespace = (): void => {
    while (cursor < text.length && /[\u0020\u0009\u000a\u000d]/.test(text[cursor])) cursor += 1;
  };

  const parseString = (): string => {
    if (text[cursor] !== '"') fail("Expected a JSON string");
    const start = cursor;
    cursor += 1;
    while (cursor < text.length) {
      const char = text[cursor];
      if (char === '"') {
        cursor += 1;
        let parsed: unknown;
        try {
          parsed = JSON.parse(text.slice(start, cursor));
        } catch {
          fail("Invalid JSON string");
        }
        if (typeof parsed !== "string") return fail("Invalid JSON string");
        const parsedString = parsed as string;
        assertValidUnicode(parsedString, "JSON string");
        return parsedString;
      }
      if (char === "\\") {
        cursor += 1;
        if (cursor >= text.length) fail("Incomplete JSON escape");
        const escape = text[cursor];
        if (escape === "u") {
          const hex = text.slice(cursor + 1, cursor + 5);
          if (!/^[0-9a-fA-F]{4}$/.test(hex)) fail("Invalid Unicode escape");
          cursor += 5;
          continue;
        }
        if (!'"\\/bfnrt'.includes(escape)) fail("Invalid JSON escape");
        cursor += 1;
        continue;
      }
      if (char.charCodeAt(0) < 0x20) fail("Unescaped control character");
      cursor += 1;
    }
    return fail("Unterminated JSON string");
  };

  const parseNumber = (): number => {
    const match = text.slice(cursor).match(/^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/);
    if (!match) return fail("Invalid JSON number");
    const token = (match as RegExpMatchArray)[0];
    cursor += token.length;
    const value = Number(token);
    if (!Number.isFinite(value)) fail("JSON number is outside the finite IEEE-754 range");
    return value;
  };

  const parseArray = (): unknown[] => {
    cursor += 1;
    skipWhitespace();
    const result: unknown[] = [];
    if (text[cursor] === "]") {
      cursor += 1;
      return result;
    }
    while (true) {
      result.push(parseValue());
      skipWhitespace();
      if (text[cursor] === "]") {
        cursor += 1;
        return result;
      }
      if (text[cursor] !== ",") fail("Expected ',' or ']' in array");
      cursor += 1;
      skipWhitespace();
    }
  };

  const parseObject = (): Record<string, unknown> => {
    cursor += 1;
    skipWhitespace();
    const result: Record<string, unknown> = Object.create(null);
    const keys = new Set<string>();
    if (text[cursor] === "}") {
      cursor += 1;
      return result;
    }
    while (true) {
      if (text[cursor] !== '"') fail("Expected object member name");
      const key = parseString();
      if (keys.has(key)) fail("Duplicate object member " + JSON.stringify(key));
      keys.add(key);
      skipWhitespace();
      if (text[cursor] !== ":") fail("Expected ':' after object member name");
      cursor += 1;
      skipWhitespace();
      result[key] = parseValue();
      skipWhitespace();
      if (text[cursor] === "}") {
        cursor += 1;
        return result;
      }
      if (text[cursor] !== ",") fail("Expected ',' or '}' in object");
      cursor += 1;
      skipWhitespace();
    }
  };

  const parseValue = (): unknown => {
    skipWhitespace();
    const char = text[cursor];
    if (char === '"') return parseString();
    if (char === "{") return parseObject();
    if (char === "[") return parseArray();
    if (char === "-" || (char >= "0" && char <= "9")) return parseNumber();
    if (text.startsWith("true", cursor)) {
      cursor += 4;
      return true;
    }
    if (text.startsWith("false", cursor)) {
      cursor += 5;
      return false;
    }
    if (text.startsWith("null", cursor)) {
      cursor += 4;
      return null;
    }
    return fail("Expected a JSON value");
  };

  const parsed = parseValue();
  skipWhitespace();
  if (cursor !== text.length) fail("Unexpected trailing content");
  return parsed;
}

export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const stableBytes = Uint8Array.from(bytes);
  const digest = await crypto.subtle.digest("SHA-256", stableBytes as unknown as BufferSource);
  return Array.from(new Uint8Array(digest), (value) => value.toString(16).padStart(2, "0")).join("");
}

export async function digestJcs(value: unknown): Promise<string> {
  const canonical = canonicalizeJcs(value);
  return "sha256:" + await sha256Hex(encoder.encode(canonical));
}

export interface RootCommandDigestInput {
  protocol: "GM_GAME_COMMAND_V1";
  operation_id: string;
  idempotency_key: string;
  principal: { user_id: string; role: string };
  scope: {
    scope_type: "world" | "campaign" | "room";
    world_id: string;
    campaign_id: string | null;
    room_id: string | null;
  };
  actor_id: string;
  command_type: string;
  expected_revisions: Record<string, number | null>;
  payload: Record<string, unknown>;
}

export function rootDigestSemantic(input: RootCommandDigestInput): Record<string, unknown> {
  return {
    protocol: input.protocol,
    operation_id: input.operation_id,
    idempotency_key: input.idempotency_key,
    principal: { user_id: input.principal.user_id, role: input.principal.role },
    scope: {
      scope_type: input.scope.scope_type,
      world_id: input.scope.world_id,
      campaign_id: input.scope.campaign_id,
      room_id: input.scope.room_id,
    },
    actor_id: input.actor_id,
    command_type: input.command_type,
    expected_revisions: input.expected_revisions,
    payload: input.payload,
  };
}

export async function rootRequestDigest(input: RootCommandDigestInput): Promise<string> {
  return digestJcs(rootDigestSemantic(input));
}

export interface OwnerDigestInput {
  contract_version: "GM_OWNER_API_V1";
  command_id: string;
  operation_id: string;
  source_engine: string;
  target_engine: string;
  command_type: string;
  scope_type: "world" | "campaign" | "room";
  world_id: string;
  campaign_id: string | null;
  room_id: string | null;
  actor_id: string;
  event_id: string | null;
  consumer_id: string | null;
  idempotency_key: string;
  expected_revision: Record<string, unknown> | null;
  correlation_id: string | null;
  causation_id: string | null;
  payload: Record<string, unknown>;
  authorization_context: {
    issuer: string;
    subject: string;
    capabilities: string[];
    policy_version: string;
    scope_digest: string;
    audience: string;
  };
}

function assertCanonicalCapabilities(capabilities: string[]): string[] {
  if (!Array.isArray(capabilities)) throw new TypeError("authorization_context.capabilities must be an array.");
  let previous: string | undefined;
  for (const capability of capabilities) {
    if (typeof capability !== "string" || !capability.length || /[^\x20-\x7e]/.test(capability)) {
      throw new TypeError("Capabilities must be non-empty printable ASCII strings.");
    }
    if (previous !== undefined && previous >= capability) {
      throw new TypeError("Capabilities must be unique and ASCII-ordinal ascending.");
    }
    previous = capability;
  }
  return capabilities;
}

export function ownerDigestSemantic(input: OwnerDigestInput): Record<string, unknown> {
  const capabilities = assertCanonicalCapabilities(input.authorization_context.capabilities);
  return {
    contract_version: input.contract_version,
    command_id: input.command_id,
    operation_id: input.operation_id,
    source_engine: input.source_engine,
    target_engine: input.target_engine,
    command_type: input.command_type,
    scope_type: input.scope_type,
    world_id: input.world_id,
    campaign_id: input.campaign_id,
    room_id: input.room_id,
    actor_id: input.actor_id,
    event_id: input.event_id,
    consumer_id: input.consumer_id,
    idempotency_key: input.idempotency_key,
    expected_revision: input.expected_revision,
    correlation_id: input.correlation_id,
    causation_id: input.causation_id,
    payload: input.payload,
    authorization_context: {
      issuer: input.authorization_context.issuer,
      subject: input.authorization_context.subject,
      capabilities,
      policy_version: input.authorization_context.policy_version,
      scope_digest: input.authorization_context.scope_digest,
      audience: input.authorization_context.audience,
    },
  };
}

export async function ownerRequestDigest(input: OwnerDigestInput): Promise<string> {
  return digestJcs(ownerDigestSemantic(input));
}
