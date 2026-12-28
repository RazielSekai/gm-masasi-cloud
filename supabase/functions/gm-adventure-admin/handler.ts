import { createAdventurePackageImportServiceV1 } from "../_shared/adventure-package-import-service.v1.ts";
import { createAdventurePackageStorageByteSourceV1 } from "../_shared/adventure-package-storage.v1.ts";
import { buildAdventureGmContextV1 } from "../_shared/adventure-context-builder.v1.ts";
import { createAdventureTransitionSupabaseDependenciesV1 } from "../_shared/adventure-transition-supabase.v1.ts";

type AnyRecord = Record<string, any>;
type Dependencies = {
  env: (name: string) => string | undefined;
  fetch: typeof globalThis.fetch;
  timeoutMs?: number;
};

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ROOM_CODE_RE = /^[A-Z0-9]{6,10}$/;
const SLUG_RE = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const SEMVER_RE = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9]\d*|\d*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$/;
const MAX_BODY_BYTES = 12 * 1024;
const MAX_RESPONSE_BYTES = 512 * 1024;
const DEFAULT_TIMEOUT_MS = 12_000;

function isRecord(value: unknown): value is AnyRecord {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

async function readBounded(request: Request, maxBytes: number): Promise<string> {
  if (!request.body) return "";
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const item = await reader.read();
    if (item.done) break;
    total += item.value.byteLength;
    if (total > maxBytes) {
      try { await reader.cancel(); } catch { /* best effort */ }
      throw new Error("request_too_large");
    }
    chunks.push(item.value);
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
}

function parseJson(text: string): unknown {
  try { return JSON.parse(text); } catch { return null; }
}

function timeoutSignal(timeoutMs: number) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  return { controller, clear: () => clearTimeout(timer) };
}

async function fetchJson(
  fetcher: typeof fetch,
  url: string,
  init: RequestInit,
  timeoutMs: number,
  maxBytes = MAX_RESPONSE_BYTES,
): Promise<{ status: number; data: unknown }> {
  const timeout = timeoutSignal(timeoutMs);
  try {
    const response = await fetcher(url, { ...init, signal: timeout.controller.signal });
    if (!response.body) return { status: response.status, data: null };
    const reader = response.body.getReader();
    const chunks: Uint8Array[] = [];
    let total = 0;
    while (true) {
      const item = await reader.read();
      if (item.done) break;
      total += item.value.byteLength;
      if (total > maxBytes) {
        try { await reader.cancel(); } catch { /* best effort */ }
        throw new Error("response_too_large");
      }
      chunks.push(item.value);
    }
    const bytes = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    const bodyText = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    return { status: response.status, data: parseJson(bodyText) };
  } catch (error) {
    if (timeout.controller.signal.aborted) throw new Error("upstream_timeout");
    if (error instanceof Error && ["response_too_large"].includes(error.message)) throw error;
    throw new Error("upstream_unavailable");
  } finally {
    timeout.clear();
  }
}

function validateRequest(value: unknown): {
  action: "assign_campaign" | "get_context" | "list_campaigns";
  roomCode: string;
  gmKey: string;
  campaignId?: string;
  campaignVersion?: string;
} {
  if (!isRecord(value) || value.protocol !== "GM_ADVENTURE_ADMIN_V1" ||
      (value.action !== "assign_campaign" && value.action !== "get_context" && value.action !== "list_campaigns")) {
    throw new Error("request_invalid");
  }
  const roomCode = typeof value.room_code === "string" ? value.room_code.trim().toUpperCase() : "";
  const gmKey = typeof value.gm_key === "string" ? value.gm_key.trim() : "";
  if (!ROOM_CODE_RE.test(roomCode) || gmKey.length < 16 || gmKey.length > 512) {
    throw new Error("room_credentials_invalid");
  }
  if (value.action === "get_context" || value.action === "list_campaigns") {
    return { action: value.action, roomCode, gmKey };
  }

  const campaignId = typeof value.campaign_id === "string" ? value.campaign_id.trim() : "";
  const campaignVersion = typeof value.campaign_version === "string" ? value.campaign_version.trim() : "";
  if (!SLUG_RE.test(campaignId) || !SEMVER_RE.test(campaignVersion)) {
    throw new Error("campaign_identity_invalid");
  }
  return { action: value.action, roomCode, gmKey, campaignId, campaignVersion };
}

export function createHandler(deps: Dependencies) {
  const timeoutMs = deps.timeoutMs ?? DEFAULT_TIMEOUT_MS;

  return async function handle(req: Request): Promise<Response> {
    const allowedOrigins = new Set([
      "https://cdn.jsdelivr.net",
      "null",
      ...(deps.env("GM_CONTEXT_ALLOWED_ORIGINS") ?? "").split(",").map(x => x.trim()).filter(Boolean),
    ]);
    allowedOrigins.add("http://127.0.0.1:8000");
    const origin = req.headers.get("origin");
    const headers: Record<string, string> = {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      vary: "Origin",
    };
    if (origin && allowedOrigins.has(origin)) headers["access-control-allow-origin"] = origin;
    const reply = (status: number, payload: unknown) =>
      new Response(JSON.stringify(payload), { status, headers });
    const fail = (status: number, code: string) =>
      reply(status, { protocol: "GM_ADVENTURE_ADMIN_V1", ok: false, error: { code } });

    if (origin && !allowedOrigins.has(origin)) return fail(403, "origin_denied");
    if (req.method === "OPTIONS") {
      if (!origin || !allowedOrigins.has(origin)) return fail(403, "origin_required_or_denied");
      headers["access-control-allow-methods"] = "POST, OPTIONS";
      headers["access-control-allow-headers"] = "authorization, apikey, content-type, x-client-info";
      return new Response(null, { status: 204, headers });
    }
    if (req.method !== "POST") return fail(405, "method_not_allowed");
    if (!(req.headers.get("content-type") ?? "").toLowerCase().includes("application/json")) {
      return fail(415, "json_required");
    }
    const declaredLength = req.headers.get("content-length");
    if (declaredLength && (!/^\d+$/.test(declaredLength) || Number(declaredLength) > MAX_BODY_BYTES)) {
      return fail(413, "request_too_large");
    }

    const supabaseUrl = (deps.env("SUPABASE_URL") ?? "").replace(/\/+$/, "");
    const anonKey = deps.env("SUPABASE_ANON_KEY") ?? deps.env("SUPABASE_PUBLISHABLE_KEY") ?? "";
    const serviceRoleKey = deps.env("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const authorization = req.headers.get("authorization") ?? "";
    const suppliedApiKey = req.headers.get("apikey") ?? "";
    if (!supabaseUrl || !anonKey || !serviceRoleKey) return fail(503, "adventure_admin_not_configured");
    if (!/^Bearer [A-Za-z0-9._~-]+$/i.test(authorization) || !suppliedApiKey || suppliedApiKey !== anonKey) {
      return fail(401, "user_session_required");
    }

    let rawBody: string;
    try { rawBody = await readBounded(req, MAX_BODY_BYTES); }
    catch { return fail(413, "request_too_large"); }
    const body = parseJson(rawBody);
    let command: ReturnType<typeof validateRequest>;
    try { command = validateRequest(body); }
    catch (error) {
      return fail(400, error instanceof Error ? error.message : "request_invalid");
    }

    try {
      // Confirm the JWT represents a permanent Supabase user, not anon auth.
      const user = await fetchJson(deps.fetch, supabaseUrl + "/auth/v1/user", {
        method: "GET",
        headers: { apikey: anonKey, authorization },
      }, timeoutMs, 32 * 1024);
      if (user.status !== 200 || !isRecord(user.data) ||
          typeof user.data.id !== "string" || !UUID_RE.test(user.data.id) ||
          user.data.is_anonymous === true) {
        return fail(403, "permanent_user_required");
      }

      // Reuse the existing GM authorization boundary: permanent user session
      // plus room code and GM capability. Player invite keys are never accepted.
      const roster = await fetchJson(deps.fetch, supabaseUrl + "/rest/v1/rpc/dnd_get_gm_player_roster_v1", {
        method: "POST",
        headers: {
          apikey: anonKey,
          authorization,
          "content-type": "application/json",
          accept: "application/json",
        },
        body: JSON.stringify({ p_room_code: command.roomCode, p_gm_key: command.gmKey }),
      }, timeoutMs, 64 * 1024);
      if (roster.status !== 200 || !isRecord(roster.data) ||
          typeof roster.data.room_id !== "string" || !UUID_RE.test(roster.data.room_id) ||
          !Array.isArray(roster.data.players)) {
        return fail(403, "gm_room_authorization_rejected");
      }
      const roomId = roster.data.room_id;

      const importService = createAdventurePackageImportServiceV1({
        storage: { supabaseUrl, serviceRoleKey, fetchImpl: deps.fetch, timeoutMs },
        registry: { supabaseUrl, serviceRoleKey, fetchImpl: deps.fetch, timeoutMs },
      });
      const storageByteSource = createAdventurePackageStorageByteSourceV1({
        supabaseUrl,
        serviceRoleKey,
        fetchImpl: deps.fetch,
        timeoutMs,
      });

      if (command.action === "list_campaigns") {
        const campaigns = await importService.listCampaignManifests();
        return reply(200, {
          protocol: "GM_ADVENTURE_ADMIN_V1",
          ok: true,
          status: "campaigns_ready",
          campaigns,
        });
      }

      if (command.action === "assign_campaign") {
        const manifest = await importService.getCampaignManifest(command.campaignId!, command.campaignVersion!);
        if (!manifest) return fail(404, "campaign_not_registered");

        const loaded = await importService.loadCampaign(manifest, storageByteSource);
        if (!loaded.ok) {
          return fail(409, "campaign_package_graph_invalid");
        }
        for (const pkg of loaded.loaded_packages) {
          const metadata = await importService.getPackageMetadata(
            pkg.package_kind, pkg.package_id, pkg.package_version,
          );
          if (!metadata || metadata.content_sha256 !== pkg.content_sha256) {
            return fail(409, "campaign_package_metadata_mismatch");
          }
        }

        const startAdventureId = String(manifest.start_adventure_id);
        const startAdventure = loaded.campaign.adventure_modules.find(
          (item) => item.package_id === startAdventureId,
        );
        if (!startAdventure || typeof startAdventure.start_node_id !== "string" ||
            !/^node:[a-z0-9]+(?:-[a-z0-9]+)*$/.test(startAdventure.start_node_id)) {
          return fail(409, "campaign_start_node_invalid");
        }

        const assigned = await fetchJson(deps.fetch, supabaseUrl + "/rest/v1/rpc/gm_adventure_assign_campaign_v1", {
          method: "POST",
          headers: {
            apikey: serviceRoleKey,
            authorization: "Bearer " + serviceRoleKey,
            "content-type": "application/json",
            accept: "application/json",
          },
          body: JSON.stringify({
            p_room_id: roomId,
            p_campaign_id: manifest.campaign_id,
            p_campaign_version: manifest.campaign_version,
            p_adventure_package_id: startAdventure.package_id,
            p_adventure_package_version: startAdventure.package_version,
            p_start_node_id: startAdventure.start_node_id,
          }),
        }, timeoutMs, 32 * 1024);
        if (assigned.status !== 200 || !isRecord(assigned.data)) return fail(503, "campaign_assignment_unavailable");
        if (assigned.data.status === "conflict") return fail(409, "room_campaign_assignment_conflict");
        if (assigned.data.status === "rejected") return fail(409, "campaign_assignment_rejected");
        if (assigned.data.status !== "assigned" && assigned.data.status !== "already_assigned") {
          return fail(503, "campaign_assignment_response_invalid");
        }
        const currentCursor = await fetchJson(deps.fetch, supabaseUrl + "/rest/v1/rpc/gm_adventure_get_cursor_v1", {
          method: "POST",
          headers: {
            apikey: serviceRoleKey,
            authorization: "Bearer " + serviceRoleKey,
            "content-type": "application/json",
            accept: "application/json",
          },
          body: JSON.stringify({ p_room_id: roomId }),
        }, timeoutMs, 32 * 1024);
        if (currentCursor.status !== 200 || !isRecord(currentCursor.data) ||
            currentCursor.data.status !== "found" || !isRecord(currentCursor.data.cursor) ||
            typeof currentCursor.data.cursor.active_node_id !== "string" ||
            !Number.isSafeInteger(currentCursor.data.cursor.revision)) {
          return fail(503, "campaign_assignment_cursor_unavailable");
        }
        return reply(200, {
          protocol: "GM_ADVENTURE_ADMIN_V1",
          ok: true,
          status: assigned.data.status,
          assignment: {
            campaign_id: manifest.campaign_id,
            campaign_version: manifest.campaign_version,
            adventure_package_id: currentCursor.data.cursor.package_id,
            adventure_package_version: currentCursor.data.cursor.package_version,
            active_node_id: currentCursor.data.cursor.active_node_id,
            cursor_revision: currentCursor.data.cursor.revision,
          },
        });
      }

      const assignment = await fetchJson(deps.fetch, supabaseUrl + "/rest/v1/rpc/gm_adventure_get_room_assignment_v1", {
        method: "POST",
        headers: {
          apikey: serviceRoleKey,
          authorization: "Bearer " + serviceRoleKey,
          "content-type": "application/json",
          accept: "application/json",
        },
        body: JSON.stringify({ p_room_id: roomId }),
      }, timeoutMs, 32 * 1024);
      if (assignment.status !== 200 || !isRecord(assignment.data)) {
        return fail(503, "room_campaign_assignment_lookup_unavailable");
      }
      if (assignment.data.status === "not_found") {
        return reply(200, { protocol: "GM_ADVENTURE_ADMIN_V1", ok: true, status: "not_assigned", context: null });
      }
      if (assignment.data.status !== "found" || !isRecord(assignment.data.assignment)) {
        return fail(503, "room_campaign_assignment_invalid");
      }
      const assignmentValue = assignment.data.assignment;
      const manifest = await importService.getCampaignManifest(
        String(assignmentValue.campaign_id),
        String(assignmentValue.campaign_version),
      );
      if (!manifest) return fail(503, "assigned_campaign_manifest_missing");

      const loaded = await importService.loadCampaign(manifest, storageByteSource);
      if (!loaded.ok) return fail(503, "assigned_campaign_package_graph_invalid");
      for (const pkg of loaded.loaded_packages) {
        const metadata = await importService.getPackageMetadata(
          pkg.package_kind, pkg.package_id, pkg.package_version,
        );
        if (!metadata || metadata.content_sha256 !== pkg.content_sha256) {
          return fail(503, "assigned_campaign_package_metadata_mismatch");
        }
      }

      const cursor = await fetchJson(deps.fetch, supabaseUrl + "/rest/v1/rpc/gm_adventure_get_cursor_v1", {
        method: "POST",
        headers: {
          apikey: serviceRoleKey,
          authorization: "Bearer " + serviceRoleKey,
          "content-type": "application/json",
          accept: "application/json",
        },
        body: JSON.stringify({ p_room_id: roomId }),
      }, timeoutMs, 32 * 1024);
      if (cursor.status !== 200 || !isRecord(cursor.data) || cursor.data.status !== "found" ||
          !isRecord(cursor.data.cursor) ||
          cursor.data.cursor.package_id !== assignmentValue.adventure_package_id ||
          cursor.data.cursor.package_version !== assignmentValue.adventure_package_version ||
          typeof cursor.data.cursor.active_node_id !== "string") {
        return fail(503, "adventure_cursor_invalid");
      }

      const adventure = loaded.campaign.adventure_modules.find(
        (item) => item.package_id === assignmentValue.adventure_package_id &&
          item.package_version === assignmentValue.adventure_package_version,
      );
      const adventurePin = (manifest.adventure_modules as AnyRecord[]).find(
        (item) => item.package_id === assignmentValue.adventure_package_id &&
          item.package_version === assignmentValue.adventure_package_version,
      );
      const worldPin = manifest.world as AnyRecord;
      const worldSha = loaded.loaded_packages.find(
        (item) => item.package_kind === "world" && item.package_id === worldPin.package_id &&
          item.package_version === worldPin.package_version,
      )?.content_sha256;
      const adventureSha = loaded.loaded_packages.find(
        (item) => item.package_kind === "adventure" &&
          item.package_id === assignmentValue.adventure_package_id &&
          item.package_version === assignmentValue.adventure_package_version,
      )?.content_sha256;
      if (!adventure || !adventurePin || !worldSha || !adventureSha) {
        return fail(503, "adventure_context_dependencies_missing");
      }

      // Campaign assignment reads immutable package bytes from private Storage.
      // The transition adapter reads its own immutable SQL package registry.
      // Bridge the active, digest-verified adventure into that registry before
      // exposing a GM context, so an assigned campaign is transition-ready.
      try {
        const transitionDependencies = createAdventureTransitionSupabaseDependenciesV1({
          supabaseUrl,
          serviceRoleKey,
          fetchImpl: deps.fetch,
          timeoutMs,
        });
        const registration = await transitionDependencies.registerPackage(adventure);
        if (!isRecord(registration) ||
            !["registered_or_existing", "registered", "already_registered"].includes(String(registration.status))) {
          return fail(503, "adventure_transition_package_registration_unavailable");
        }
      } catch {
        return fail(503, "adventure_transition_package_registration_unavailable");
      }

      const context = buildAdventureGmContextV1({
        manifestValue: manifest,
        worldPackageValue: loaded.campaign.world,
        worldContentSha256: worldSha,
        adventurePackageValue: adventure,
        adventureContentSha256: adventureSha,
        referencePackages: loaded.loaded_packages
          .filter((item) => item.package_kind === "reference")
          .map((item) => ({
            package_id: item.package_id,
            package_version: item.package_version,
            content_sha256: item.content_sha256,
            package_value: item.package_value,
          })),
        activeNodeId: cursor.data.cursor.active_node_id,
      });
      if (!context.ok) return fail(503, "adventure_gm_context_invalid");

      return reply(200, {
        protocol: "GM_ADVENTURE_ADMIN_V1",
        ok: true,
        status: "context_ready",
        context: context.context,
      });
    } catch (error) {
      const code = error instanceof Error ? error.message : "adventure_admin_failed";
      console.error("[gm-adventure-admin] request failed", { code });
      return fail(503, code === "upstream_timeout" ? code : "adventure_admin_unavailable");
    }
  };
}
