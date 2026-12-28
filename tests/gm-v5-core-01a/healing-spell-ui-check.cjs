'use strict';
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');

const path = 's02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html';
const html = fs.readFileSync(path, 'utf8');

// Compile each inline application script without executing UI or contacting Supabase.
let compiled = 0;
for (const match of html.matchAll(/<script\\b([^>]*)>([\\s\\S]*?)<\\/script>/gi)) {
  if (!/\\bsrc\\s*=/.test(match[1]) && match[2].trim()) {
    new vm.Script(match[2], { filename: path + '#inline-' + compiled });
    compiled += 1;
  }
}
assert.ok(compiled > 0, 'The standalone V5 application must contain inline JavaScript.');
assert.match(html, /async function processPendingStoryHealingRolls\\(nextSnapshot\\)/,
  'Player UI must consume GM-authored healing markers through S-02.');
assert.match(html, /s02_roll_gm_spell_healing_v1/,
  'Player UI must request the server-authoritative S-02 healing receipt.');
assert.match(html, /cure_wounds_touch_healing/,
  'Cure Wounds must use the canonical verified 2014 effect id.');
assert.match(html, /healing_word_heal/,
  'Healing Word must use the canonical verified 2014 effect id.');
assert.match(html, /S-02 makbuzu: %s/,
  'The party roll message must expose the receipt id so the GM can submit it to V5 Runtime.');
console.log('V5 healing spell UI syntax and S-02 receipt integration verified (' + compiled + ' inline scripts).');
