import { digestJcs } from "./gm-v5-canonical.ts";

export const NARRATIVE_BRIDGE_PROTOCOL = "GM_NARRATIVE_BRIDGE_V1" as const;
export const NARRATIVE_BRIDGE_AUDIENCE = "gm-v5-narrative-bridge" as const;
export const NARRATIVE_BRIDGE_POLICY_VERSION = "v5-narrative-bridge-v1" as const;
export const NARRATIVE_BRIDGE_CAPABILITIES = ["context.read", "narrative.turn"] as const;
export const NARRATIVE_BRIDGE_COMMAND_TYPE = "narrative.turn" as const;

export type NarrativeBridgeIdentity = {
  request_id: string;
  operation_id: string;
  room_code: string;
  room_id: string;
  user_id: string;
  member_id: string;
  user_message: string;
  npc_ids: string[];
};

export async function narrativeBridgeScopeDigest(
  identity: Pick<NarrativeBridgeIdentity, "room_id" | "user_id" | "member_id">,
): Promise<string> {
  return await digestJcs({
    scope_type: "room",
    room_id: identity.room_id,
    user_id: identity.user_id,
    member_id: identity.member_id,
  });
}

export async function narrativeBridgeRequestDigest(
  identity: Omit<NarrativeBridgeIdentity, "room_id">,
): Promise<string> {
  return await digestJcs({
    protocol: NARRATIVE_BRIDGE_PROTOCOL,
    schema_version: 1,
    request_id: identity.request_id,
    operation_id: identity.operation_id,
    room_code: identity.room_code,
    user_id: identity.user_id,
    member_id: identity.member_id,
    user_message: identity.user_message,
    npc_ids: identity.npc_ids,
  });
}

export function narrativeBridgeExpectation(
  identity: NarrativeBridgeIdentity,
  scopeDigest: string,
  requestDigest: string,
  requiredCapability: "context.read" | "narrative.turn",
) {
  return {
    audience: NARRATIVE_BRIDGE_AUDIENCE,
    scopeDigest,
    commandId: identity.request_id,
    operationId: identity.operation_id,
    requestDigest,
    actorId: "player:" + identity.member_id,
    commandType: NARRATIVE_BRIDGE_COMMAND_TYPE,
    requiredCapability,
  } as const;
}
