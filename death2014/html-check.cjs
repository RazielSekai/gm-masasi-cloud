'use strict';
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const html = fs.readFileSync('s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html', 'utf8');
const source = fs.readFileSync('death2014/html-integration.js', 'utf8').trimEnd();

// Compile the staged integration source without executing it or contacting Supabase.
new vm.Script(source, { filename: 'death2014/html-integration.js' });
assert.match(html, /async function s02Call\(name,args\)/, 'Canonical A16.35.1 S-02 UI must expose its authenticated S-02 RPC helper');
assert.match(html, /async function loadSnapshot\(forceRender=false\)/, 'Canonical A16.35.1 S-02 UI must expose the snapshot refresh contract');
assert.match(html, /function getPublicRoomState\(/, 'Canonical A16.35.1 S-02 UI must expose authoritative public room state');
assert.match(source, /s02Call\(name,\s*\{\s*p_code:\s*session\.code/);
assert.match(source, /death2014_turn_result/);
assert.match(source, /s02_authorize/);
assert.match(source, /s02_roll_v2/);

// A source file is not an integration unless its exact block is embedded in the application.
assert.ok(html.includes(source), 'Death Saves integration must be embedded in the canonical A16.35.1 S-02 UI.');
assert.equal(html.split(source).length - 1, 1, 'Death Saves integration must be embedded exactly once in the canonical A16.35.1 S-02 UI.');

// Compile inline scripts from the canonical standalone A16.35.1 S-02 UI without executing application code.
for (const match of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
  if (!/\bsrc\s*=/.test(match[1]) && match[2].trim()) new vm.Script(match[2]);
}
console.log('Death 2014 adapter, host contracts and embedded canonical A16.35.1 panel verified.');
