import test from 'node:test';
import assert from 'node:assert/strict';
import {
  buildAutomaticToolPlan,
  buildContextBundle,
  deriveSceneNpcIds,
  splitSerializedBundle,
  validateContextRequest,
} from './context.ts';
import { createHandler } from './handler.ts';
import { signRuntimeAttestation } from '../_shared/gm-v5-attestation.ts';
import {
  NARRATIVE_BRIDGE_AUDIENCE,
  NARRATIVE_BRIDGE_CAPABILITIES,
  NARRATIVE_BRIDGE_COMMAND_TYPE,
  NARRATIVE_BRIDGE_POLICY_VERSION,
  narrativeBridgeRequestDigest,
  narrativeBridgeScopeDigest,
} from '../_shared/gm-v5-narrative-bridge.ts';

const ROOM_MEMORY = {
  room_id: '10000000-0000-4000-8000-000000000001',
  room_code: 'CTX001',
  turn_no: 7,
  memory_revision: 12,
  gm_memory: {
    revision: 12,
    scene: 'Old mill at dusk',
    game_time_seconds: 3600,
    travel_days_elapsed: 1,
    combat: { active: false, turn_index: 0 },
    npcs: [
      { id: 'npc:watcher', name: 'Watcher', in_scene: true, facts: ['Saw the silver token'], status: 'present' },
      { id: 'npc:smuggler', name: 'Smuggler', status: 'unknown' },
    ],
    quests: [{ id: 'quest:north-road', title: 'Northern road', status: 'in_progress' }],
    clues: [{ id: 'clue:silver-token', summary: 'A notched copper token' }],
    decisions: [],
    open_threads: [{ id: 'hook:old-promise', title: 'Old promise', status: 'open' }],
    character_facts: [],
  },
};

function createTestEnv(overrides = {}) {
  return {
    SUPABASE_URL: 'https://example.supabase.co',
    SUPABASE_ANON_KEY: 'anon-test-key',
    GM_CONTEXT_ALLOWED_ORIGINS: 'https://gm.example.test',
    ...overrides,
  };
}

function makeFetch({ user = { id: 'user-1', is_anonymous: false }, rpcOverrides = {}, authStatus = 200 } = {}) {
  const calls = [];
  const fetchImpl = async (input, init = {}) => {
    const url = String(input);
    calls.push({ url, init, body: init.body ? JSON.parse(String(init.body)) : null });
    if (url.endsWith('/auth/v1/user')) {
      return new Response(JSON.stringify(user), { status: authStatus, headers: { 'Content-Type': 'application/json' } });
    }
    const match = url.match(/\/rest\/v1\/rpc\/([^/]+)$/);
    if (!match) return new Response('not found', { status: 404 });
    const rpc = match[1];
    if (rpcOverrides[rpc]) return await rpcOverrides[rpc]({ url, init, body: JSON.parse(String(init.body)) });
    if (rpc === 'dnd_get_gm_memory_v1') return new Response(JSON.stringify(ROOM_MEMORY), { status: 200 });
    if (rpc === 'dnd_get_narrative_context_read_v1') {
      return new Response(JSON.stringify({
        room_turn_no: 7,
        session: { q_streak: 1, tension: 3, active_hooks: ['hook:old-promise'], resolved_hooks: [] },
        npc_context: [{ npc_id: 'npc:watcher', private_agenda: 'Return the token', known_fact_refs: ['clue:silver-token'], unaware_fact_refs: ['clue:sealed-letter'], relationships: [] }],
        context_limits: { side_effects: false },
      }), { status: 200 });
    }
    if (rpc === 'dnd_search_gm_memory_archive_v1') {
      return new Response(JSON.stringify({ records: [{ collection: 'clues', record_key: 'clue:token', record: { summary: 'Earlier token clue' }, source: 'archive', source_turn: 3, score: 0.6 }], count: 1 }), { status: 200 });
    }
    if (rpc === 'dnd_search_gm_story_archive_v1') {
      return new Response(JSON.stringify({ records: [{ source_type: 'journal', record_key: 'event:token', source_turn: 3, record: { title: 'The token was found' }, snippet: 'The caravan master showed the copper token.', score: 0.7 }], count: 1 }), { status: 200 });
    }
    return new Response(JSON.stringify({ message: `unknown rpc ${rpc}` }), { status: 404 });
  };
  return { fetchImpl, calls };
}

function request(body, headers = {}) {
  return new Request('https://function.example.test/gm-context', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: 'Bearer user-access-token',
      Origin: 'https://gm.example.test',
      ...headers,
    },
    body: JSON.stringify(body),
  });
}

function baseBody(overrides = {}) {
  return {
    protocol: 'GM_CONTEXT_V1',
    schema_version: 1,
    request_id: '30000000-0000-4000-8000-000000000001',
    room_code: 'CTX001',
    gm_key: 'secret-room-gm-key',
    ...overrides,
  };
}

test('NPC auto-selection trusts scene flags and resolves direct addresses from room memory only', () => {
  const memory = { npcs: [
    { id: 'npc:watcher', name: 'Watcher', in_scene: true },
    { id: 'npc:mentioned-only', name: 'Mentioned', location: 'Old mill' },
    { id: 'npc:guest', name: 'Guest', is_present: true },
  ] };
  assert.deepEqual(deriveSceneNpcIds(memory), ['npc:watcher', 'npc:guest']);
  assert.deepEqual(deriveSceneNpcIds(memory, ['npc:mentioned-only']), ['npc:mentioned-only']);
  assert.deepEqual(
    deriveSceneNpcIds(memory, [], 'Mentioned konuş benimle', true),
    ['npc:watcher', 'npc:guest', 'npc:mentioned-only'],
  );
  assert.deepEqual(
    deriveSceneNpcIds(memory, [], 'Bir zamanlar Mentioned ile karşılaşmıştım.', true),
    ['npc:watcher', 'npc:guest'],
    'an incidental mention must not load private NPC context',
  );
  assert.deepEqual(
    deriveSceneNpcIds(memory, [], 'Mentioned konuş benimle'),
    ['npc:watcher', 'npc:guest'],
    'without the explicit server-side resolution opt-in, the original scoped behavior remains',
  );
});

test('request validation rejects unknown root fields and invalid NPC ids', () => {
  assert.throws(() => validateContextRequest(baseBody({ service_role: 'nope' })), /unsupported top-level/);
  assert.throws(() => validateContextRequest(baseBody({ npc_ids: ['npc:Watcher'] })), /valid npc/);
  assert.throws(() => validateContextRequest(baseBody({ budget_chars: 20_000 })), /budget_chars/);
  assert.throws(() => validateContextRequest(baseBody({ npc_address_query: 'x'.repeat(4_001) })), /npc_address_query/);
});

test('automatic plan is read-only and bounded', () => {
  const parsed = validateContextRequest(baseBody({ query: 'copper token', npc_ids: ['npc:watcher'] }));
  const plan = buildAutomaticToolPlan(parsed);
  assert.deepEqual(plan.map((x) => x.name), [
    'get_npc_context_readonly', 'search_memory_archive', 'search_story_archive',
  ]);
  assert.ok(plan.length + 1 <= 6);
  assert.ok(!plan.some((x) => /inventory|roll|apply|save|write|publish/i.test(x.name)));
});

test('explicit tool router rejects mutation and inventory RPC names', () => {
  assert.throws(() => validateContextRequest(baseBody({
    tool_calls: [{ name: 'dnd_get_gm_inventory_delta_v4', arguments: {} }],
  })), /unsupported tool/);
  assert.throws(() => validateContextRequest(baseBody({
    tool_calls: [{ name: 'get_npc_context_readonly', arguments: { npc_ids: ['npc:watcher'], room_code: 'EVIL' } }],
  })), /unsupported arguments/);
});

test('automatic routing only calls tools relevant to requested targets', () => {
  const parsed = validateContextRequest(baseBody({
    query: 'copper token', npc_ids: ['npc:watcher'], targets: ['scene', 'combat'],
  }));
  assert.deepEqual(buildAutomaticToolPlan(parsed), []);
});

test('inventory and currency fields are excluded even when present in active GM memory', () => {
  const parsed = validateContextRequest(baseBody({ targets: ['scene'] }));
  const result = buildContextBundle(parsed, { gmMemory: {
    ...ROOM_MEMORY,
    gm_memory: { ...ROOM_MEMORY.gm_memory, inventory: [{ item: 'secret sword' }], currency: { gold: 500 } },
  } });
  assert.equal('inventory' in result.bundle.other_state, false);
  assert.equal('currency' in result.bundle.other_state, false);
  assert.ok(result.warnings.some((x) => x.includes('mechanics_state_excluded_from_context:inventory')));
});

test('unknown and private root memory fields fail closed and never reach the model bundle', () => {
  const parsed = validateContextRequest(baseBody({ targets: ['scene'] }));
  const source = {
    ...ROOM_MEMORY,
    gm_memory: {
      ...ROOM_MEMORY.gm_memory,
      campaign: 'Razielin İntikamı',
      last_checkpoint_turn: 6,
      checkpoint: { status: 'pending', handoff_summary: 'A safe campaign checkpoint.' },
      character_facts: [{ player_id: 'player-1', fact: 'private character secret marker' }],
      private_notes: 'private notes marker',
      api_token: 'api token marker',
      service_role: 'service role marker',
      unknown_extension: { hidden: 'unclassified marker' },
    },
  };
  const result = buildContextBundle(parsed, { gmMemory: source });
  const serialized = JSON.stringify(result.bundle);
  assert.equal(result.bundle.active_state.campaign, 'Razielin İntikamı');
  assert.equal(result.bundle.active_state.last_checkpoint_turn, 6);
  assert.equal(result.bundle.active_state.checkpoint.handoff_summary, 'A safe campaign checkpoint.');
  assert.deepEqual(result.bundle.other_state, {});
  for (const marker of ['private character secret marker', 'private notes marker', 'api token marker', 'service role marker', 'unclassified marker']) {
    assert.equal(serialized.includes(marker), false, marker + ' leaked into model context');
  }
  assert.ok(result.excluded.some((x) => x.source_id === 'gm_memory:character_facts'));
  assert.ok(result.excluded.some((x) => x.source_id === 'gm_memory:private_notes' && x.reason === 'unknown_memory_field_not_projected'));
  assert.ok(result.warnings.some((x) => x.includes('unknown_memory_field_not_projected:api_token')));
});

test('bundle preserves current authoritative state and includes source manifest entries', () => {
  const parsed = validateContextRequest(baseBody({ query: 'copper token', npc_ids: ['npc:watcher'] }));
  const { bundle, included, warnings } = buildContextBundle(parsed, {
    gmMemory: ROOM_MEMORY,
    npcContext: {
      room_turn_no: 7,
      session: {
        tension: 3,
        last_resolved_hooks: ['The previous turn resolved the old promise'],
        resolved_hooks: ['Historical resolved item'],
      },
      npc_context: [{ npc_id: 'npc:watcher', private_agenda: 'Return the token' }],
    },
    memoryArchive: { records: [{ collection: 'clues', record_key: 'clue:token', record: { summary: 'Old clue' }, score: 0.5 }] },
    storyArchive: { records: [{ source_type: 'journal', record_key: 'event:token', source_turn: 4, snippet: 'Token trail' }] },
  });
  assert.equal(bundle.active_state.combat.active, false);
  assert.equal(bundle.active_state.game_time_seconds, 3600);
  assert.equal(bundle.collections.npcs[0].id, 'npc:watcher');
  assert.equal(bundle.collections.quests[0].id, 'quest:north-road');
  assert.equal(bundle.narrative_context.npc_context[0].private_agenda, 'Return the token');
  assert.deepEqual(bundle.narrative_context.session.last_resolved_hooks, ['The previous turn resolved the old promise']);
  assert.deepEqual(bundle.narrative_context.session.resolved_hooks, ['Historical resolved item']);
  assert.ok(included.some((x) => x.source_id === 'dnd_rooms.gm_memory'));
  assert.ok(warnings.some((x) => x.includes('game_time_seconds_is_authoritative')));
  assert.equal(JSON.stringify(bundle).includes('secret-room-gm-key'), false);
});

test('private personality profiles remain in GM-only NPC context and are removed from public NPC collections', () => {
  const profile = {
    version: 1,
    npc_id: 'npc:watcher',
    status: 'provisional',
    temperament: ['calculating'],
    moral_style: ['self_serving'],
    social_strategy: ['manipulative'],
    conflict_response: ['deceive'],
    deception_tendency: 'habitual',
    empathy_scope: 'narrow',
    primary_drive: 'Denetimi ve kazancı elinde tutmak',
    secondary_drive: '',
    fears: ['Denetimi kaybetmek'],
    vulnerabilities: ['Kibir'],
    boundaries: [],
    voice: { register: 'Kısa ve buyurgan', rhythm: 'Ölçülü' },
    confidence: 'medium',
    evidence: { observed: ['Gelenleri uzun süre süzdü.'], inferred: [], unknown: [] },
    revision: 1,
  };
  const parsed = validateContextRequest(baseBody({ targets: ['npc'], npc_ids: ['npc:watcher'] }));
  const result = buildContextBundle(parsed, {
    gmMemory: {
      ...ROOM_MEMORY,
      gm_memory: {
        ...ROOM_MEMORY.gm_memory,
        npcs: [{
          id: 'npc:watcher', name: 'Watcher', in_scene: true,
          race: 'Elf', age: 'orta yaşlı', gender: 'Kadın',
          appearance: 'Uzun gümüş saçlı, ince yapılı; koyu yeşil nöbetçi pelerini giyer.',
          role: 'Nöbetçi', personality: 'Soğukkanlı',
          personality_profile_v1: profile,
        }],
      },
    },
    npcContext: {
      room_turn_no: 7,
      session: {},
      npc_context: [{
        npc_id: 'npc:watcher',
        name: 'Watcher',
        profile: { memory_profile: { personality_profile_v1: profile } },
        private_agenda: 'GM_ONLY_AGENDA_MARKER',
      }],
    },
  });

  assert.equal(result.bundle.collections.npcs[0].personality, 'Soğukkanlı');
  assert.equal(result.bundle.collections.npcs[0].race, 'Elf');
  assert.equal(result.bundle.collections.npcs[0].age, 'orta yaşlı');
  assert.equal(result.bundle.collections.npcs[0].gender, 'Kadın');
  assert.equal(result.bundle.collections.npcs[0].role, 'Nöbetçi');
  assert.match(result.bundle.collections.npcs[0].appearance, /gümüş saçlı/);
  assert.equal(result.bundle.collections.npcs[0].personality_profile_v1, undefined);
  assert.deepEqual(result.bundle.narrative_context.npc_context[0].profile.memory_profile.personality_profile_v1, profile);
  assert.equal(JSON.stringify(result.bundle.collections.npcs).includes('Denetimi ve kazancı'), false);
  assert.equal(JSON.stringify(result.bundle.narrative_context).includes('GM_ONLY_AGENDA_MARKER'), true);
});

test('inventory requests are explicitly marked unavailable without consuming event batches', () => {
  const parsed = validateContextRequest(baseBody({ targets: ['inventory'] }));
  const result = buildContextBundle(parsed, { gmMemory: ROOM_MEMORY });
  assert.ok(result.warnings.some((x) => x.includes('inventory_not_loaded')));
});

test('bundle marks absent private NPC context rather than calling the mutating legacy RPC', () => {
  const parsed = validateContextRequest(baseBody({ npc_ids: ['npc:watcher'] }));
  const result = buildContextBundle(parsed, { gmMemory: ROOM_MEMORY });
  assert.equal(result.bundle.narrative_context, null);
  assert.ok(result.warnings.some((x) => x.includes('migration 20261222200000')));
});

test('serialized bundle splitting is lossless, including Unicode text', () => {
  const raw = JSON.stringify({ text: 'Raziel, Külkapanı, 🐉 ve Türkçe karakterler'.repeat(20) });
  const chunks = splitSerializedBundle(raw, 31);
  assert.ok(chunks.every((chunk) => chunk.length <= 31));
  assert.equal(chunks.join(''), raw);
  assert.deepEqual(JSON.parse(chunks.join('')), JSON.parse(raw));
});

test('authenticated request returns a GM_CONTEXT_V1 bundle and never echoes the GM key', async () => {
  const { fetchImpl, calls } = makeFetch();
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const response = await handler(request(baseBody({ query: 'copper token', npc_ids: ['npc:watcher'] })));
  assert.equal(response.status, 200);
  const data = await response.json();
  assert.equal(data.protocol, 'GM_CONTEXT_V1');
  assert.equal(data.room.memory_revision, 12);
  assert.equal(data.bundle.active_state.scene, 'Old mill at dusk');
  assert.equal(data.bundle.narrative_context.npc_context[0].npc_id, 'npc:watcher');
  assert.equal(JSON.stringify(data).includes('secret-room-gm-key'), false);
  assert.equal(calls.filter((x) => x.url.includes('/rest/v1/rpc/')).length, 4);
  for (const call of calls.filter((x) => x.url.includes('/rest/v1/rpc/'))) {
    assert.equal(call.init.headers.Authorization, 'Bearer user-access-token');
    assert.equal(call.init.headers.apikey, 'anon-test-key');
  }
});

test('handler derives explicitly present NPC ids from active GM memory before routing context tools', async () => {
  const { fetchImpl, calls } = makeFetch();
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const response = await handler(request(baseBody()));
  assert.equal(response.status, 200);
  const data = await response.json();
  const npcCall = calls.find((x) => x.url.endsWith('/rpc/dnd_get_narrative_context_read_v1'));
  assert.deepEqual(npcCall.body.p_npc_ids, ['npc:watcher']);
  assert.deepEqual(data.request_scope.npc_ids_used, ['npc:watcher']);
  assert.equal(data.bundle.narrative_context.npc_context[0].npc_id, 'npc:watcher');
  assert.ok(!data.manifest.warnings.some((warning) => warning.includes('migration_not_applied')));
});

test('first direct address loads a not-yet-present NPC personality from the same room memory', async () => {
  const memory = {
    ...ROOM_MEMORY,
    gm_memory: {
      ...ROOM_MEMORY.gm_memory,
      npcs: [
        ...ROOM_MEMORY.gm_memory.npcs,
        { id: 'npc:smuggler', name: 'Smuggler', status: 'unknown', location: 'Old mill' },
      ],
    },
  };
  const { fetchImpl, calls } = makeFetch({
    rpcOverrides: {
      dnd_get_gm_memory_v1: async () =>
        new Response(JSON.stringify(memory), { status: 200, headers: { 'Content-Type': 'application/json' } }),
      dnd_get_narrative_context_read_v1: async ({ body }) =>
        new Response(JSON.stringify({
          room_turn_no: 7,
          session: { q_streak: 0, tension: 3, active_hooks: [], resolved_hooks: [] },
          npc_context: body.p_npc_ids.includes('npc:smuggler') ? [{
            npc_id: 'npc:smuggler',
            name: 'Smuggler',
            profile: {
              summary: 'Kârını herkesten önce düşünen, temkinli bir kaçakçı.',
              memory_profile: { personality_profile_v1: { temperament: ['hesapçı'] } },
            },
            private_agenda: 'Yükü denetimden önce gizlice elden çıkarmak.',
            known_fact_refs: [],
            unaware_fact_refs: [],
            relationships: [],
          }] : [],
          context_limits: { side_effects: false },
        }), { status: 200, headers: { 'Content-Type': 'application/json' } }),
    },
  });
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const userMessage = 'x'.repeat(1_100) + ' Smuggler konuş benimle';
  const response = await handler(request(baseBody({
    query: userMessage.slice(0, 1_000),
    npc_address_query: userMessage,
  })));
  assert.equal(response.status, 200);
  const data = await response.json();
  const npcCall = calls.find((x) => x.url.endsWith('/rpc/dnd_get_narrative_context_read_v1'));
  assert.deepEqual(npcCall.body.p_npc_ids, ['npc:watcher', 'npc:smuggler']);
  assert.ok(data.request_scope.npc_ids_used.includes('npc:smuggler'));
  assert.equal(data.bundle.narrative_context.npc_context[0].npc_id, 'npc:smuggler');
  assert.match(data.bundle.narrative_context.npc_context[0].private_agenda, /Yükü denetimden önce/);
});

test('missing, invalid and anonymous sessions are rejected', async () => {
  const anon = makeFetch({ user: { id: 'anon-1', is_anonymous: true } });
  const handlerAnon = createHandler({ env: (name) => createTestEnv()[name], fetch: anon.fetchImpl });
  const anonResponse = await handlerAnon(request(baseBody()));
  assert.equal(anonResponse.status, 403);
  assert.equal((await anonResponse.json()).error.code, 'ANONYMOUS_USER_BLOCKED');

  const invalid = makeFetch({ authStatus: 401 });
  const handlerInvalid = createHandler({ env: (name) => createTestEnv()[name], fetch: invalid.fetchImpl });
  const invalidResponse = await handlerInvalid(request(baseBody()));
  assert.equal(invalidResponse.status, 401);

  const { fetchImpl, calls } = makeFetch();
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const noAuth = await handler(request(baseBody(), { Authorization: '' }));
  assert.equal(noAuth.status, 401);
  assert.equal(calls.length, 0);
});

test('a missing is_anonymous flag is not treated as a verified non-anonymous user', async () => {
  const { fetchImpl, calls } = makeFetch({ user: { id: 'user-without-anonymous-flag' } });
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const response = await handler(request(baseBody()));
  assert.equal(response.status, 403);
  assert.equal((await response.json()).error.code, 'ANONYMOUS_USER_BLOCKED');
  assert.equal(calls.some((x) => x.url.includes('/rest/v1/rpc/')), false);
});

test('malformed declared Content-Length is rejected before reading or authenticating', async () => {
  const { fetchImpl, calls } = makeFetch();
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const req = new Request('https://function.example.test/gm-context', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Content-Length': 'not-a-number',
      Authorization: 'Bearer user-access-token',
      Origin: 'https://gm.example.test',
    },
    body: JSON.stringify(baseBody()),
  });
  const response = await handler(req);
  assert.equal(response.status, 413);
  assert.equal((await response.json()).error.code, 'BODY_TOO_LARGE');
  assert.equal(calls.length, 0);
});

test('oversized chunked request bodies are rejected while streaming, before authentication or RPC access', async () => {
  const { fetchImpl, calls } = makeFetch();
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const oversized = JSON.stringify(baseBody()) + ' '.repeat(24 * 1024);
  const req = new Request('https://function.example.test/gm-context', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: 'Bearer user-access-token',
      Origin: 'https://gm.example.test',
    },
    body: oversized,
  });
  const response = await handler(req);
  assert.equal(response.status, 413);
  assert.equal((await response.json()).error.code, 'BODY_TOO_LARGE');
  assert.equal(calls.length, 0);
});

test('origin and method boundaries are enforced', async () => {
  const { fetchImpl } = makeFetch();
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const blocked = await handler(request(baseBody(), { Origin: 'https://evil.example' }));
  assert.equal(blocked.status, 403);
  const get = await handler(new Request('https://function.example.test/gm-context', { method: 'GET' }));
  assert.equal(get.status, 405);
  const preflight = await handler(new Request('https://function.example.test/gm-context', { method: 'OPTIONS', headers: { Origin: 'https://gm.example.test' } }));
  assert.equal(preflight.status, 204);
});

test('a missing read-only narrative migration is surfaced while active memory remains available', async () => {
  const { fetchImpl } = makeFetch({ rpcOverrides: {
    dnd_get_narrative_context_read_v1: async () => new Response(JSON.stringify({ code: 'PGRST202', message: 'function not found' }), { status: 404 }),
  } });
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const response = await handler(request(baseBody({ npc_ids: ['npc:watcher'] })));
  assert.equal(response.status, 200);
  const data = await response.json();
  assert.equal(data.bundle.active_state.scene, 'Old mill at dusk');
  assert.ok(data.manifest.warnings.some((x) => x.includes('migration_not_applied')));
});

test('large bundles are returned in reassemblable parts instead of truncating facts', async () => {
  const huge = { ...ROOM_MEMORY, gm_memory: { ...ROOM_MEMORY.gm_memory, npcs: [{ id: 'npc:watcher', name: 'Watcher', facts: ['çok uzun bilgi '.repeat(900)] }] } };
  const { fetchImpl } = makeFetch({ rpcOverrides: {
    dnd_get_gm_memory_v1: async () => new Response(JSON.stringify(huge), { status: 200 }),
  } });
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl });
  const response = await handler(request(baseBody({ budget_chars: 3_000, targets: ['npc'] })));
  assert.equal(response.status, 200);
  const data = await response.json();
  assert.equal(data.bundle, null);
  assert.ok(data.bundle_parts.length > 1);
  assert.ok(data.bundle_parts.every((part) => part.content.length <= 3_000));
  const rebuilt = JSON.parse(data.bundle_parts.map((part) => part.content).join(''));
  assert.ok(rebuilt.collections.npcs[0].facts[0].includes('çok uzun bilgi'));
});

test('per-user rate limiter blocks the 11th request in its window', async () => {
  let now = 100_000;
  const { fetchImpl } = makeFetch();
  const handler = createHandler({ env: (name) => createTestEnv()[name], fetch: fetchImpl, now: () => now++ });
  let last;
  for (let i = 0; i < 11; i++) last = await handler(request(baseBody({ request_id: `30000000-0000-4000-8000-${String(i + 1).padStart(12, '0')}` })));
  assert.equal(last.status, 429);
  assert.equal((await last.json()).error.code, 'RATE_LIMITED');
});

test('NPC archive and active memory strip private personality profiles from public context', () => {
  const privateProfile = {
    revision: 1,
    status: 'provisional',
    primary_drive: 'ARCHIVE_PRIVATE_DRIVE_SENTINEL',
  };

  const gmMemory = {
    ...ROOM_MEMORY.gm_memory,
    npcs: ROOM_MEMORY.gm_memory.npcs.map((npc) =>
      npc.id === 'npc:watcher'
        ? { ...npc, personality_profile_v1: privateProfile }
        : npc
    ),
  };

  const archiveNpcRecord = {
    id: 'npc:watcher',
    name: 'Watcher archive',
    summary: 'Watcher guarded the old mill.',
    personality_profile_v1: privateProfile,
    memory_profile: {
      personality_profile_v1: {
        primary_drive: 'NESTED_MEMORY_PRIVATE_SENTINEL',
      },
    },
    profile: {
      personality_profile_v1: {
        primary_drive: 'NESTED_PROFILE_PRIVATE_SENTINEL',
      },
      memory_profile: {
        personality_profile_v1: {
          primary_drive: 'NESTED_PROFILE_MEMORY_PRIVATE_SENTINEL',
        },
      },
    },
  };

  const parsed = validateContextRequest(baseBody({
    query: 'copper token',
    npc_ids: ['npc:watcher'],
    targets: ['npc', 'clues', 'past_events'],
  }));

  const { bundle } = buildContextBundle(parsed, {
    gmMemory: { ...ROOM_MEMORY, gm_memory: gmMemory },
    npcContext: {
      room_turn_no: 7,
      npc_context: [{
        npc_id: 'npc:watcher',
        private_agenda: 'Return the token',
      }],
    },
    memoryArchive: {
      records: [
        {
          collection: 'npcs',
          record_key: 'npc:watcher',
          record: archiveNpcRecord,
          score: 0.8,
        },
        {
          collection: 'clues',
          record_key: 'clue:token',
          record: { summary: 'Old clue' },
          score: 0.5,
        },
      ],
    },
  });

  const activeNpc = bundle.collections.npcs.find(
    (npc) => npc.id === 'npc:watcher'
  );

  assert.ok(activeNpc);
  assert.equal(activeNpc.personality_profile_v1, undefined);

  const archivedNpc = bundle.retrieved.memory_archive.find(
    (row) => row.collection === 'npcs'
  );

  assert.ok(archivedNpc);
  assert.equal(archivedNpc.record.name, 'Watcher archive');
  assert.equal(archivedNpc.record.summary, 'Watcher guarded the old mill.');
  assert.equal(archivedNpc.record.personality_profile_v1, undefined);
  assert.equal(
    archivedNpc.record.memory_profile.personality_profile_v1,
    undefined
  );
  assert.equal(
    archivedNpc.record.profile.personality_profile_v1,
    undefined
  );
  assert.equal(
    archivedNpc.record.profile.memory_profile.personality_profile_v1,
    undefined
  );

  assert.ok(
    bundle.retrieved.memory_archive.some(
      (row) => row.collection === 'clues' && row.record.summary === 'Old clue'
    )
  );

  assert.equal(
    bundle.narrative_context.npc_context[0].private_agenda,
    'Return the token'
  );

  const serialized = JSON.stringify(bundle);
  for (const marker of [
    'ARCHIVE_PRIVATE_DRIVE_SENTINEL',
    'NESTED_MEMORY_PRIVATE_SENTINEL',
    'NESTED_PROFILE_PRIVATE_SENTINEL',
    'NESTED_PROFILE_MEMORY_PRIVATE_SENTINEL',
  ]) {
    assert.equal(serialized.includes(marker), false, `${marker} leaked`);
  }
});

const runtimeServiceRoleToken = 'sb_secret_test-runtime-context-key';

async function makeRuntimeContextBody({
  userMessage = 'Raziel bakır jetonu soruyor.',
  requestId = '31000000-0000-4000-8000-000000000001',
  operationId = '32000000-0000-4000-8000-000000000001',
  userId = '33000000-0000-4000-8000-000000000001',
  memberId = '34000000-0000-4000-8000-000000000001',
  roomCode = 'CTX001',
  npcIds = ['npc:watcher'],
} = {}) {
  const pair = await crypto.subtle.generateKey(
    { name: 'ECDSA', namedCurve: 'P-256' },
    true,
    ['sign', 'verify'],
  );
  const privateJwk = await crypto.subtle.exportKey('jwk', pair.privateKey);
  const exportedPublic = await crypto.subtle.exportKey('jwk', pair.publicKey);
  const publicJwk = { ...exportedPublic, key_ops: ['verify'] };
  const identity = {
    request_id: requestId,
    operation_id: operationId,
    room_code: roomCode,
    room_id: ROOM_MEMORY.room_id,
    user_id: userId,
    member_id: memberId,
    user_message: userMessage,
    npc_ids: npcIds,
  };
  const scopeDigest = await narrativeBridgeScopeDigest(identity);
  const requestDigest = await narrativeBridgeRequestDigest(identity);
  const attestation = await signRuntimeAttestation({
    algorithm: 'ES256',
    keyId: 'runtime-key-01',
    privateJwk,
    issuer: 'gm-v5-runtime',
    subject: 'user:' + userId,
    audience: NARRATIVE_BRIDGE_AUDIENCE,
    policyVersion: NARRATIVE_BRIDGE_POLICY_VERSION,
    capabilities: [...NARRATIVE_BRIDGE_CAPABILITIES],
    scopeDigest,
    commandId: requestId,
    operationId,
    requestDigest,
    actorId: 'player:' + memberId,
    commandType: NARRATIVE_BRIDGE_COMMAND_TYPE,
    ttlSeconds: 60,
  }, { nowMs: Date.now(), randomUUID: () => '35000000-0000-4000-8000-000000000001' });

  return {
    body: {
      protocol: 'GM_CONTEXT_RUNTIME_V1',
      schema_version: 1,
      request_id: requestId,
      operation_id: operationId,
      room_code: roomCode,
      user_id: userId,
      member_id: memberId,
      user_message: userMessage,
      npc_ids: npcIds,
      runtime_attestation: attestation,
      query: userMessage,
      targets: ['scene', 'npc'],
      budget_chars: 8_500,
      tool_calls: [],
    },
    publicJwk,
    userId,
    memberId,
  };
}

test('signed V5 Runtime context is verified server-side and uses only service-role GM RPC calls', async () => {
  const bridge = await makeRuntimeContextBody();
  const serviceRoleKey = runtimeServiceRoleToken;
  const rpcOverrides = {
    s02_get_runtime_room_context_v1: async ({ body }) => {
      assert.equal(body.p_code, 'CTX001');
      assert.equal(body.p_user_id, bridge.userId);
      return new Response(JSON.stringify({
        status: 'ok',
        room_id: ROOM_MEMORY.room_id,
        room_code: 'CTX001',
        user_id: bridge.userId,
        member_id: bridge.memberId,
        gm_key: 'server-only-gm-key',
      }), { status: 200 });
    },
    gm_v5_get_runtime_verification_key_v1: async ({ body }) => {
      assert.equal(body.p_key_id, 'runtime-key-01');
      return new Response(JSON.stringify({
        status: 'active',
        key_id: 'runtime-key-01',
        algorithm: 'ES256',
        public_jwk: bridge.publicJwk,
        not_before_ms: null,
        not_after_ms: null,
      }), { status: 200 });
    },
    dnd_get_gm_memory_v1: async ({ body, init }) => {
      assert.equal(body.p_gm_key, 'server-only-gm-key');
      assert.equal(init.headers.Authorization, undefined);
      assert.equal(init.headers.apikey, serviceRoleKey);
      return new Response(JSON.stringify(ROOM_MEMORY), { status: 200 });
    },
  };
  const { fetchImpl, calls } = makeFetch({ rpcOverrides });
  const handler = createHandler({
    env: (name) => createTestEnv({
      SUPABASE_SERVICE_ROLE_KEY: serviceRoleKey,
      GM_V5_NARRATIVE_BRIDGE_ENABLED: 'true',
    })[name],
    fetch: fetchImpl,
  });
  const response = await handler(request(bridge.body, {
    apikey: serviceRoleKey,
    Authorization: '',
  }));
  assert.equal(response.status, 200);
  const data = await response.json();
  assert.equal(data.protocol, 'GM_CONTEXT_V1');
  assert.equal(data.room.memory_revision, 12);
  assert.equal(data.bundle.active_state.scene, 'Old mill at dusk');
  assert.equal(JSON.stringify(data).includes('server-only-gm-key'), false);

  assert.equal(calls.some((x) => x.url.endsWith('/auth/v1/user')), false);
  const rpcCalls = calls.filter((x) => x.url.includes('/rest/v1/rpc/'));
  assert.ok(rpcCalls.length >= 3);
  for (const call of rpcCalls) {
    assert.equal(call.init.headers.Authorization, undefined);
    assert.equal(call.init.headers.apikey, serviceRoleKey);
  }
});

test('signed Runtime first contact resolves an NPC from the full signed message, not the truncated archive query', async () => {
  const userMessage = 'x'.repeat(1_100) + ' Smuggler konuş benimle';
  const bridge = await makeRuntimeContextBody({ userMessage, npcIds: [] });
  // This is how the Orchestrator bounds archive-search text while keeping the
  // original player message intact in the signed Runtime envelope.
  bridge.body.query = userMessage.slice(0, 1_000);
  const memory = {
    ...ROOM_MEMORY,
    gm_memory: {
      ...ROOM_MEMORY.gm_memory,
      npcs: [
        ...ROOM_MEMORY.gm_memory.npcs,
        { id: 'npc:smuggler', name: 'Smuggler', status: 'unknown' },
      ],
    },
  };
  const serviceRoleKey = runtimeServiceRoleToken;
  const { fetchImpl, calls } = makeFetch({
    rpcOverrides: {
      s02_get_runtime_room_context_v1: async () => new Response(JSON.stringify({
        status: 'ok',
        room_id: ROOM_MEMORY.room_id,
        room_code: 'CTX001',
        user_id: bridge.userId,
        member_id: bridge.memberId,
        gm_key: 'server-only-gm-key',
      }), { status: 200 }),
      gm_v5_get_runtime_verification_key_v1: async () => new Response(JSON.stringify({
        status: 'active',
        key_id: 'runtime-key-01',
        algorithm: 'ES256',
        public_jwk: bridge.publicJwk,
        not_before_ms: null,
        not_after_ms: null,
      }), { status: 200 }),
      dnd_get_gm_memory_v1: async () =>
        new Response(JSON.stringify(memory), { status: 200 }),
      dnd_get_narrative_context_read_v1: async ({ body }) =>
        new Response(JSON.stringify({
          room_turn_no: 7,
          session: { q_streak: 0, tension: 3, active_hooks: [], resolved_hooks: [] },
          npc_context: body.p_npc_ids.includes('npc:smuggler') ? [{
            npc_id: 'npc:smuggler',
            name: 'Smuggler',
            private_agenda: 'Denetimden önce yükü elden çıkarmak.',
            profile: { summary: 'Hesapçı ve temkinli bir kaçakçı.' },
            known_fact_refs: [],
            unaware_fact_refs: [],
            relationships: [],
          }] : [],
          context_limits: { side_effects: false },
        }), { status: 200 }),
    },
  });
  const handler = createHandler({
    env: (name) => createTestEnv({
      SUPABASE_SERVICE_ROLE_KEY: serviceRoleKey,
      GM_V5_NARRATIVE_BRIDGE_ENABLED: 'true',
    })[name],
    fetch: fetchImpl,
  });
  const response = await handler(request(bridge.body, {
    apikey: serviceRoleKey,
    Authorization: '',
  }));
  assert.equal(response.status, 200);
  const data = await response.json();
  const npcCall = calls.find((x) => x.url.endsWith('/rpc/dnd_get_narrative_context_read_v1'));
  assert.deepEqual(npcCall.body.p_npc_ids, ['npc:watcher', 'npc:smuggler']);
  assert.ok(data.bundle.narrative_context.npc_context.some((npc) => npc.npc_id === 'npc:smuggler'));
  assert.equal(
    data.bundle.narrative_context.npc_context.find((npc) => npc.npc_id === 'npc:smuggler').private_agenda,
    'Denetimden önce yükü elden çıkarmak.',
  );
});

test('signed Runtime first contact resolves an NPC from the full signed message, not the truncated archive query', async () => {
  const userMessage = 'x'.repeat(1_100) + ' Smuggler konuş benimle';
  const bridge = await makeRuntimeContextBody({ userMessage, npcIds: [] });
  // The Orchestrator bounds archive-search text separately; identity still signs
  // the complete player message carried in the Runtime envelope.
  bridge.body.query = userMessage.slice(0, 1_000);
  const memory = {
    ...ROOM_MEMORY,
    gm_memory: {
      ...ROOM_MEMORY.gm_memory,
      npcs: [
        ...ROOM_MEMORY.gm_memory.npcs,
        { id: 'npc:smuggler', name: 'Smuggler', status: 'unknown' },
      ],
    },
  };
  const serviceRoleKey = runtimeServiceRoleToken;
  const { fetchImpl, calls } = makeFetch({
    rpcOverrides: {
      s02_get_runtime_room_context_v1: async () => new Response(JSON.stringify({
        status: 'ok',
        room_id: ROOM_MEMORY.room_id,
        room_code: 'CTX001',
        user_id: bridge.userId,
        member_id: bridge.memberId,
        gm_key: 'server-only-gm-key',
      }), { status: 200 }),
      gm_v5_get_runtime_verification_key_v1: async () => new Response(JSON.stringify({
        status: 'active',
        key_id: 'runtime-key-01',
        algorithm: 'ES256',
        public_jwk: bridge.publicJwk,
        not_before_ms: null,
        not_after_ms: null,
      }), { status: 200 }),
      dnd_get_gm_memory_v1: async () =>
        new Response(JSON.stringify(memory), { status: 200 }),
      dnd_get_narrative_context_read_v1: async ({ body }) =>
        new Response(JSON.stringify({
          room_turn_no: 7,
          session: { q_streak: 0, tension: 3, active_hooks: [], resolved_hooks: [] },
          npc_context: body.p_npc_ids.includes('npc:smuggler') ? [{
            npc_id: 'npc:smuggler',
            name: 'Smuggler',
            private_agenda: 'Denetimden önce yükü elden çıkarmak.',
            profile: { summary: 'Hesapçı ve temkinli bir kaçakçı.' },
            known_fact_refs: [],
            unaware_fact_refs: [],
            relationships: [],
          }] : [],
          context_limits: { side_effects: false },
        }), { status: 200 }),
    },
  });
  const handler = createHandler({
    env: (name) => createTestEnv({
      SUPABASE_SERVICE_ROLE_KEY: serviceRoleKey,
      GM_V5_NARRATIVE_BRIDGE_ENABLED: 'true',
    })[name],
    fetch: fetchImpl,
  });
  const response = await handler(request(bridge.body, {
    apikey: serviceRoleKey,
    Authorization: '',
  }));
  assert.equal(response.status, 200);
  const data = await response.json();
  const npcCall = calls.find((x) => x.url.endsWith('/rpc/dnd_get_narrative_context_read_v1'));
  assert.deepEqual(npcCall.body.p_npc_ids, ['npc:watcher', 'npc:smuggler']);
  assert.ok(data.bundle.narrative_context.npc_context.some((npc) => npc.npc_id === 'npc:smuggler'));
  assert.equal(
    data.bundle.narrative_context.npc_context.find((npc) => npc.npc_id === 'npc:smuggler').private_agenda,
    'Denetimden önce yükü elden çıkarmak.',
  );
});

test('signed Runtime context rejects a changed player message before loading GM memory', async () => {
  const bridge = await makeRuntimeContextBody();
  bridge.body.user_message = 'A different forged player message';
  const { fetchImpl, calls } = makeFetch({
    rpcOverrides: {
      s02_get_runtime_room_context_v1: async () => new Response(JSON.stringify({
        status: 'ok',
        room_id: ROOM_MEMORY.room_id,
        room_code: 'CTX001',
        user_id: bridge.userId,
        member_id: bridge.memberId,
        gm_key: 'server-only-gm-key',
      }), { status: 200 }),
      gm_v5_get_runtime_verification_key_v1: async () => new Response(JSON.stringify({
        status: 'active',
        key_id: 'runtime-key-01',
        algorithm: 'ES256',
        public_jwk: bridge.publicJwk,
      }), { status: 200 }),
    },
  });
  const serviceRoleKey = runtimeServiceRoleToken;
  const handler = createHandler({
    env: (name) => createTestEnv({
      SUPABASE_SERVICE_ROLE_KEY: serviceRoleKey,
      GM_V5_NARRATIVE_BRIDGE_ENABLED: 'true',
    })[name],
    fetch: fetchImpl,
  });
  const response = await handler(request(bridge.body, {
    apikey: serviceRoleKey,
    Authorization: '',
  }));
  assert.equal(response.status, 403);
  assert.equal((await response.json()).error.code, 'RUNTIME_ATTESTATION_INVALID');
  assert.equal(calls.some((x) => x.url.endsWith('/rest/v1/rpc/dnd_get_gm_memory_v1')), false);
});

test('signed Runtime context rejects a player JWT even when a valid service apikey is also present', async () => {
  const bridge = await makeRuntimeContextBody();
  const { fetchImpl, calls } = makeFetch();
  const handler = createHandler({
    env: (name) => createTestEnv({
      SUPABASE_SERVICE_ROLE_KEY: runtimeServiceRoleToken,
      GM_V5_NARRATIVE_BRIDGE_ENABLED: 'true',
    })[name],
    fetch: fetchImpl,
  });
  const response = await handler(request(bridge.body, {
    apikey: runtimeServiceRoleToken,
    Authorization: 'Bearer user-access-token',
  }));
  assert.equal(response.status, 401);
  assert.equal((await response.json()).error.code, 'RUNTIME_SERVICE_ROLE_REQUIRED');
  assert.equal(calls.filter((x) => x.url.includes('/rest/v1/rpc/')).length, 0);
});

test('Runtime Context protocol cannot be invoked with a user JWT or without its feature flag', async () => {
  const bridge = await makeRuntimeContextBody();
  let calls = 0;
  const { fetchImpl } = makeFetch({
    rpcOverrides: {
      s02_get_runtime_room_context_v1: async () => {
        calls += 1;
        return new Response('{}', { status: 403 });
      },
    },
  });
  const handler = createHandler({ env: (name) => createTestEnv({
    SUPABASE_SERVICE_ROLE_KEY: runtimeServiceRoleToken,
    GM_V5_NARRATIVE_BRIDGE_ENABLED: 'true',
  })[name], fetch: fetchImpl });

  const response = await handler(request(bridge.body, { Authorization: 'Bearer user-access-token' }));
  assert.equal(response.status, 401);
  assert.equal(calls, 0);
});
