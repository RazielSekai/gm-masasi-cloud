'use strict';
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const html = fs.readFileSync('s02/GM_Masasi_A16_35_0_S02.html', 'utf8');
const source = fs.readFileSync('death2014/html-integration.js', 'utf8').trimEnd();
assert.equal(html.split(source).length - 1, 1, 'HTML must contain the exact integration source once');
const marker = '  async function rpc(name,args,options={}){';
assert.ok(html.indexOf(source) < html.indexOf(marker), 'integration must share the application scope');
// Compile inline scripts without executing the application or contacting Supabase.
for (const match of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
  if (!/\bsrc\s*=/.test(match[1]) && match[2].trim()) new vm.Script(match[2]);
}
console.log('HTML integration source and inline scripts verified.');
