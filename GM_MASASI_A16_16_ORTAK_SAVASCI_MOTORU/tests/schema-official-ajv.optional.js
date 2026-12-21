'use strict';
/*
 * OPSİYONEL — RESMİ JSON Schema 2020-12 doğrulaması (ajv). Çalıştırma: npm i ajv && npm run test:schema:ajv
 * Bu dosya `*.test.js` desenine UYMAZ; `npm test` içinde çalışmaz. Üretim ortamında ajv kurulu değilse çıkış kodu 3 ile
 * "ATLANDI" der (başarılı sayılmaz). Teslimatın üretildiği ortamda ajv 2020 sürümü KURULAMADI (çevrimdışı) → bu betik orada ÇALIŞTIRILAMADI.
 */
const fs = require('fs'), path = require('path');
let Ajv2020; try { Ajv2020 = require('ajv/dist/2020'); } catch (e) { console.log('ATLANDI: "ajv/dist/2020" bulunamadı (ajv >= 8 gerekli). Bu, doğrulamanın geçtiği anlamına GELMEZ.'); process.exit(3); }
const root = path.join(__dirname, '..'); const J = f => JSON.parse(fs.readFileSync(path.join(root, f), 'utf8'));
const ajv = new Ajv2020({ strict: true, allErrors: true });
const vc = ajv.compile(J('schemas/combatant.v1.schema.json')), ve = ajv.compile(J('schemas/combatant-event.v1.schema.json'));
let bad = 0; const check = (ok, m) => { console.log((ok ? '[GEÇTİ] ' : '[KALDI] ') + m); if (!ok) bad++; };
check(vc(J('examples/combatant.orc-raider-01.example.json')), 'örnek savaşçı kaydı geçerli');
for (const e of J('examples/combatant-events.examples.json').examples) check(ve(e), 'örnek olay geçerli: ' + e.eventType);
const neg = J('examples/combatant.orc-raider-01.example.json'); neg.actorId = 'orc-01'; check(!vc(neg), 'npc: öneksiz actorId reddedilir');
const neg2 = J('examples/combatant.orc-raider-01.example.json'); neg2.statBlock.hitPoints.maximum = 0; check(!vc(neg2), 'maksimum Can 0 reddedilir');
process.exit(bad ? 1 : 0);
