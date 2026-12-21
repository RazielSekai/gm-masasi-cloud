'use strict';
/*
 * JSON Schema 2020-12 ALT KÜME doğrulayıcısı (yalnızca TEST yardımcısı; üretim kodu yüklemez).
 *
 * NEDEN VAR: Bu teslimatın üretildiği ortam çevrimdışıdır; resmi bir 2020-12 doğrulayıcı (ajv/dist/2020)
 * kurulamadı (yerelde yalnızca ajv 6.x → draft-07 var). Bu dosya, teslim edilen iki şemanın KULLANDIĞI
 * anahtar sözcükleri uygular. Bilinmeyen bir anahtar sözcük görürse lintSchema() HATA verir; böylece
 * şemaya desteklenmeyen sözcük eklenirse sessizce yok sayılmaz.
 *
 * Bu, resmi doğrulayıcının yerine geçmez: tests/schema-official-ajv.optional.js, ajv kurulu bir
 * ortamda (npm i ajv) aynı şemaları resmi 2020 sürümüyle doğrular. Bu ortamda ÇALIŞTIRILAMADI.
 */

const SUPPORTED = new Set(['$schema', '$id', '$defs', '$ref', 'title', 'description', 'default', 'examples', 'type', 'const', 'enum', 'required',
  'properties', 'additionalProperties', 'items', 'minItems', 'maxItems', 'uniqueItems', 'minLength', 'maxLength', 'pattern', 'minimum', 'maximum',
  'oneOf', 'anyOf', 'allOf', 'not', 'if', 'then', 'else']);
const DRAFT_2020_12 = 'https://json-schema.org/draft/2020-12/schema';

function typeOf(v) {
  if (v === null) return 'null';
  if (Array.isArray(v)) return 'array';
  return typeof v === 'number' ? (Number.isInteger(v) ? 'integer' : 'number') : typeof v;
}
function matchesType(v, t) { const a = typeOf(v); return t === a || (t === 'number' && a === 'integer'); }
function canon(v) {
  if (Array.isArray(v)) return '[' + v.map(canon).join(',') + ']';
  if (v && typeof v === 'object') return '{' + Object.keys(v).sort().map(k => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}';
  return JSON.stringify(v);
}
function resolvePointer(root, ref) {
  if (ref === '#') return root;
  if (!ref.startsWith('#/')) throw new Error('Yalnızca yerel $ref desteklenir: ' + ref);
  let cur = root;
  for (const part of ref.slice(2).split('/')) {
    const key = part.replace(/~1/g, '/').replace(/~0/g, '~');
    if (cur === null || typeof cur !== 'object' || !(key in cur)) throw new Error('$ref çözülemedi: ' + ref);
    cur = cur[key];
  }
  return cur;
}

function lintSchema(schema) {
  const problems = [];
  if (schema.$schema !== DRAFT_2020_12) problems.push('$schema 2020-12 değil: ' + schema.$schema);
  const walk = (node, path) => {
    if (node === null || typeof node !== 'object') return;
    if (Array.isArray(node)) { node.forEach((x, i) => walk(x, path + '[' + i + ']')); return; }
    for (const k of Object.keys(node)) {
      const here = path + '/' + k;
      if (!SUPPORTED.has(k) && !inPropertiesMap(path)) problems.push('Desteklenmeyen anahtar sözcük: ' + here);
      if (k === '$ref') { try { resolvePointer(schema, node[k]); } catch (e) { problems.push(here + ': ' + e.message); } }
    }
    for (const k of Object.keys(node)) {
      const v = node[k];
      if (k === 'properties' || k === '$defs') for (const pk of Object.keys(v)) walk(v[pk], path + '/' + k + '/' + pk);
      else if (['items', 'additionalProperties', 'not', 'if', 'then', 'else'].includes(k)) walk(v, path + '/' + k);
      else if (['oneOf', 'anyOf', 'allOf'].includes(k)) v.forEach((x, i) => walk(x, path + '/' + k + '[' + i + ']'));
    }
  };
  // properties/$defs haritalarının ANAHTARLARI şema sözcüğü değildir; yalnızca değerleri şemadır.
  function inPropertiesMap() { return false; }
  walk(schema, '#');
  return problems;
}

function compile(rootSchema) {
  const problems = lintSchema(rootSchema);
  if (problems.length) throw new Error('Şema lint hatası:\n' + problems.join('\n'));
  const errors = [];
  function v(schema, data, path) {
    if (schema === true) return true; if (schema === false) { errors.push({ path, keyword: 'false', message: 'şema false' }); return false; }
    if (schema.$ref !== undefined && !v(resolvePointer(rootSchema, schema.$ref), data, path)) return false;
    let ok = true;
    const fail = (keyword, message) => { errors.push({ path, keyword, message }); ok = false; };
    if (schema.type !== undefined) { const ts = Array.isArray(schema.type) ? schema.type : [schema.type]; if (!ts.some(t => matchesType(data, t))) { fail('type', 'tür ' + ts.join('|') + ' olmalı, bulundu ' + typeOf(data)); return false; } }
    if ('const' in schema && canon(schema.const) !== canon(data)) fail('const', 'değer ' + JSON.stringify(schema.const) + ' olmalı');
    if (schema.enum && !schema.enum.some(e => canon(e) === canon(data))) fail('enum', 'izinli değerlerden biri olmalı');
    if (typeof data === 'string') {
      if (schema.minLength !== undefined && [...data].length < schema.minLength) fail('minLength', 'en az ' + schema.minLength + ' karakter');
      if (schema.maxLength !== undefined && [...data].length > schema.maxLength) fail('maxLength', 'en çok ' + schema.maxLength + ' karakter');
      if (schema.pattern !== undefined && !new RegExp(schema.pattern).test(data)) fail('pattern', 'desen uyuşmuyor: ' + schema.pattern);
    }
    if (typeof data === 'number') {
      if (schema.minimum !== undefined && data < schema.minimum) fail('minimum', 'en az ' + schema.minimum);
      if (schema.maximum !== undefined && data > schema.maximum) fail('maximum', 'en çok ' + schema.maximum);
    }
    if (Array.isArray(data)) {
      if (schema.minItems !== undefined && data.length < schema.minItems) fail('minItems', 'en az ' + schema.minItems + ' öğe');
      if (schema.maxItems !== undefined && data.length > schema.maxItems) fail('maxItems', 'en çok ' + schema.maxItems + ' öğe');
      if (schema.uniqueItems && new Set(data.map(canon)).size !== data.length) fail('uniqueItems', 'öğeler benzersiz olmalı');
      if (schema.items !== undefined) data.forEach((x, i) => { if (!v(schema.items, x, path + '/' + i)) ok = false; });
    }
    if (data !== null && typeof data === 'object' && !Array.isArray(data)) {
      for (const k of schema.required || []) if (!(k in data)) fail('required', 'zorunlu alan eksik: ' + k);
      const props = schema.properties || {};
      for (const k of Object.keys(data)) {
        if (k in props) { if (!v(props[k], data[k], path + '/' + k)) ok = false; }
        else if (schema.additionalProperties === false) fail('additionalProperties', 'tanımsız alan: ' + k);
        else if (schema.additionalProperties && typeof schema.additionalProperties === 'object') { if (!v(schema.additionalProperties, data[k], path + '/' + k)) ok = false; }
      }
    }
    if (schema.allOf) for (const s of schema.allOf) if (!v(s, data, path)) ok = false;
    if (schema.anyOf) { const mark = errors.length; if (!schema.anyOf.some(s => { const m = errors.length; const r = v(s, data, path); if (r) errors.length = m; return r; })) { fail('anyOf', 'anyOf dallarının hiçbiri uymadı'); } else errors.length = mark; }
    if (schema.oneOf) {
      const mark = errors.length; let count = 0;
      for (const s of schema.oneOf) { const m = errors.length; if (v(s, data, path)) count++; errors.length = m; }
      if (count !== 1) { errors.length = mark; fail('oneOf', 'oneOf: tam olarak 1 dal uymalı, uyan: ' + count); }
    }
    if (schema.not !== undefined) { const m = errors.length; const r = v(schema.not, data, path); errors.length = m; if (r) fail('not', 'not şeması uydu'); }
    if (schema.if !== undefined) {
      const m = errors.length; const cond = v(schema.if, data, path); errors.length = m;
      if (cond && schema.then !== undefined && !v(schema.then, data, path)) ok = false;
      if (!cond && schema.else !== undefined && !v(schema.else, data, path)) ok = false;
    }
    return ok;
  }
  return function validate(data) { errors.length = 0; const valid = v(rootSchema, data, '#'); return { valid, errors: errors.slice() }; };
}

module.exports = { compile, lintSchema, DRAFT_2020_12 };
