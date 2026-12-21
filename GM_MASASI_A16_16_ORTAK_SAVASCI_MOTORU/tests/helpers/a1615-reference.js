'use strict';
/*
 * A16.15 oyuncu motorunun BİREBİR alıntıları (reference/a1615-excerpts.js) bir vm kum havuzunda yüklenir.
 * Amaç: Ortak Savaşçı Motoru'nun hasar sonuçlarının oyuncu motoruyla BİRE BİR aynı olduğunu kanıtlamak.
 * Alıntıların bağımlılıkları (characterDamageDefenses, inventoryAddTimedCondition) stub'lanır;
 * stub yalnızca savunma verisini sağlar, hasar hesabına karışmaz.
 */
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const crypto = require('crypto');

const EXCERPTS = path.join(__dirname, '..', '..', 'reference', 'a1615-excerpts.js');
const MANIFEST = path.join(__dirname, '..', '..', 'reference', 'a1615-excerpts.manifest.json');

function load() {
  const code = fs.readFileSync(EXCERPTS, 'utf8');
  const sandbox = {};
  vm.createContext(sandbox);
  vm.runInContext(
    'var characterDamageDefenses=function(c){return c.__defense;};\n' +
    'var inventoryAddTimedCondition=function(){return null;};\n' + code +
    '\nvar __api={resolveIncomingDamageEvents:resolveIncomingDamageEvents,inventoryApplyResolvedOutcome:inventoryApplyResolvedOutcome};', sandbox, { filename: 'a1615-excerpts.js' });
  const api = sandbox.__api;
  return {
    // defense: A16.15 characterDamageDefenses() çıktı biçimi
    resolveDamage(defense, events) { return JSON.parse(JSON.stringify(api.resolveIncomingDamageEvents({ __defense: defense }, JSON.parse(JSON.stringify(events))))); },
    // oyuncu gölgesi: {hp,maxHp,tempHp,conditions,name,__defense}
    applyOutcome(player, outcome, gameTime) {
      const state = { activeEffects: [], eventSequence: 0 };
      const next = api.inventoryApplyResolvedOutcome(JSON.parse(JSON.stringify(player)), state, JSON.parse(JSON.stringify(outcome)), gameTime || 0);
      return JSON.parse(JSON.stringify(next));
    }
  };
}

// Alıntıların manifest'teki SHA-256 değerleriyle uyuşup uyuşmadığını doğrular (kurcalanmamışlık).
// Dosya: başlık yorumu + boş satırla ayrılmış bloklar (clamp satırı + fonksiyonlar).
function verifyExcerptIntegrity() {
  const manifest = JSON.parse(fs.readFileSync(MANIFEST, 'utf8'));
  const code = fs.readFileSync(EXCERPTS, 'utf8');
  const body = code.slice(code.indexOf('*/') + 2).trim();
  const found = new Set(body.split('\n\n').map(b => crypto.createHash('sha256').update(b.trim()).digest('hex')));
  const problems = [];
  for (const [name, meta] of Object.entries(manifest.excerpts)) if (!found.has(meta.sha256)) problems.push(name + ': alıntı bulunamadı veya SHA-256 uyuşmuyor');
  return { sourceSha256: manifest.sourceSha256, excerptCount: Object.keys(manifest.excerpts).length, problems };
}

module.exports = { load, verifyExcerptIntegrity, EXCERPTS };
