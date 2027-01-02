/**
 * D&D 5e 2014 — Character/Class Progression Engine V1
 *
 * Pure, deterministic projection and validation. It never writes a database row.
 * Runtime must commit the returned projection with the character's revision guard.
 */

export const CLASS_KEYS = Object.freeze([
  "barbarian", "bard", "cleric", "druid", "fighter", "monk",
  "paladin", "ranger", "rogue", "sorcerer", "warlock", "wizard"
]);

const ABILITY_CODES = Object.freeze({
  kuv: "strength", day: "constitution", çev: "dexterity",
  zek: "intelligence", akı: "wisdom", kar: "charisma"
});

const CLASS_NAMES = Object.freeze({
  barbarian: ["barbarian", "barbar", "barbar"],
  bard: ["bard", "ozan"],
  cleric: ["cleric", "rahip"],
  druid: ["druid"],
  fighter: ["fighter", "savaşçı", "savasci"],
  monk: ["monk", "keşiş", "kes iş", "kesş"],
  paladin: ["paladin"],
  ranger: ["ranger", "kolcu"],
  rogue: ["rogue", "düzenbaz", "duzenbaz"],
  sorcerer: ["sorcerer", "büyücü aslı", "buyucu asli"],
  warlock: ["warlock", "sehhar"],
  wizard: ["wizard", "büyücü", "buyucu"]
});

const SPELLCASTING = Object.freeze({
  bard: { ability: "charisma", cantrips: [0, 0], known: [0, 1], slots: 1, mode: "known" },
  cleric: { ability: "wisdom", cantrips: [0, 0], slots: 1, mode: "prepared" },
  druid: { ability: "wisdom", cantrips: [0, 0], slots: 1, mode: "prepared" },
  fighter: { ability: "intelligence", cantrips: [0, 0], known: [0, 1], slots: 1, mode: "known", subclass: ["eldritch şövalyesi", "eldritch knight"] },
  paladin: { ability: "charisma", slots: 0, mode: "prepared" },
  ranger: { ability: "wisdom", known: [0, 0], slots: 1, mode: "known" },
  rogue: { ability: "intelligence", cantrips: [1, 0], known: [1, 1], slots: 2, mode: "known", subclass: ["arcane hilekar", "arcane trickster"] },
  sorcerer: { ability: "charisma", cantrips: [1, 0], known: [1, 1], slots: 2, mode: "known", points: [0, 0] },
  warlock: { ability: "charisma", cantrips: [0, 0], known: [0, 1], pact: [0, 2, 3], mode: "known" },
  wizard: { ability: "intelligence", cantrips: [0, 0], slots: 1, mode: "prepared" }
});

const MULTICLASS_CASTER = Object.freeze({
  full: new Set(["bard", "cleric", "druid", "sorcerer", "wizard"]),
  half: new Set(["paladin", "ranger"]),
  third: new Set(["fighter", "rogue"])
});

// D&D 5e 2014 PHB, "Multiclassing: Proficiencies".
// These are entry grants, not the full proficiencies gained at character creation.
const MULTICLASS_ENTRY_PROFICIENCIES = Object.freeze({
  barbarian: { shields: true, weapons: ["simple", "martial"] },
  bard: { armor: ["light"], skillCount: 1, instrumentCount: 1 },
  cleric: { armor: ["light", "medium"], shields: true },
  druid: { armor: ["light", "medium"], shields: true, restrictions: ["no_metal_armor_or_shields"] },
  fighter: { armor: ["light", "medium"], shields: true, weapons: ["simple", "martial"] },
  monk: { weapons: ["simple", "shortswords"] },
  paladin: { armor: ["light", "medium"], shields: true, weapons: ["simple", "martial"] },
  ranger: { armor: ["light", "medium"], shields: true, weapons: ["simple", "martial"], skillCount: 1 },
  rogue: { armor: ["light"], skillCount: 1, tools: ["thieves_tools"] },
  sorcerer: {},
  warlock: { armor: ["light"], weapons: ["simple"] },
  wizard: {}
});
const MULTICLASS_MUSICAL_INSTRUMENTS = new Set([
  "bagpipes", "drum", "dulcimer", "flute", "lute",
  "lyre", "horn", "pan_flute", "shawm", "viol"
]);

const ASI_LEVELS = Object.freeze({
  barbarian: [4, 8, 12, 16, 19],
  bard: [4, 8, 12, 16, 19],
  cleric: [4, 8, 12, 16, 19],
  druid: [4, 8, 12, 16, 19],
  fighter: [4, 6, 8, 12, 14, 16, 19],
  monk: [4, 8, 12, 16, 19],
  paladin: [4, 8, 12, 16, 19],
  ranger: [4, 8, 12, 16, 19],
  rogue: [4, 8, 10, 12, 16, 19],
  sorcerer: [4, 8, 12, 16, 19],
  warlock: [4, 8, 12, 16, 19],
  wizard: [4, 8, 12, 16, 19]
});

const SUBCLASS_NAME_ALIASES = Object.freeze({
  "eldritch şövalyesi": "eldritch knight",
  "arcane hilekar": "arcane trickster",
  "arcane hilekâr": "arcane trickster"
});

function requireObject(value, label) {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new TypeError(label + " bir nesne olmalı.");
  }
  return value;
}

function normalizeText(value) {
  return String(value ?? "")
    .normalize("NFD").replace(/[\u0300-\u036f]/g, "")
    .toLocaleLowerCase("tr-TR")
    .replace(/ı/g, "i")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

function toInteger(value, fallback = 0) {
  const number = Number(value);
  return Number.isInteger(number) ? number : fallback;
}

function abilityModifier(score) {
  return Math.floor((toInteger(score, 10) - 10) / 2);
}

function slug(value) {
  return normalizeText(value).replace(/\s+/g, "_");
}

function abilityScoresOf(character) {
  return character.abilityScores ?? character.baseAbilityScores ?? {};
}

function canonicalClassKey(value) {
  const needle = normalizeText(value);
  if (!needle) return null;
  for (const key of CLASS_KEYS) {
    if (normalizeText(key) === needle || CLASS_NAMES[key].some(name => normalizeText(name) === needle)) {
      return key;
    }
  }
  return null;
}

function normalizedClassHistory(character) {
  if (!Array.isArray(character.classHistory)) return null;
  return character.classHistory.map((raw, index) => {
    const key = canonicalClassKey(raw);
    if (!key) throw new RangeError("classHistory içinde geçersiz sınıf adı: " + String(raw) + " (" + (index + 1) + ")");
    return key;
  });
}

function readClassLevels(character) {
  let result = null;
  if (character.classLevels && typeof character.classLevels === "object" && !Array.isArray(character.classLevels)) {
    result = {};
    for (const [rawKey, rawLevel] of Object.entries(character.classLevels)) {
      const key = canonicalClassKey(rawKey);
      const level = toInteger(rawLevel, -1);
      if (!key || level < 0 || level > 20) throw new RangeError("classLevels içinde geçersiz sınıf veya seviye: " + rawKey);
      if (level > 0) {
        if (Object.prototype.hasOwnProperty.call(result, key)) throw new RangeError("classLevels içinde aynı sınıf birden fazla kez tanımlanamaz: " + key);
        result[key] = level;
      }
    }
  }
  const history = normalizedClassHistory(character);
  if (history) {
    if (history.length < 1 || history.length > 20) throw new RangeError("classHistory toplam karakter seviyesi kadar 1–20 kayıt içermeli.");
    const historyLevels = {};
    for (const key of history) historyLevels[key] = (historyLevels[key] ?? 0) + 1;
    if (result && (Object.keys(result).length !== Object.keys(historyLevels).length ||
        Object.entries(historyLevels).some(([key, level]) => result[key] !== level))) {
      throw new RangeError("classHistory ile classLevels sınıf seviyeleri eşleşmiyor.");
    }
    return historyLevels;
  }
  if (result) return result;
  const mainClass = canonicalClassKey(character.class);
  if (!mainClass) throw new RangeError("Karakterin geçerli bir 2014 sınıfı bulunmalı.");
  const level = Math.max(1, Math.min(20, toInteger(character.level, 1)));
  return { [mainClass]: level };
}

function classOrderOf(character, levels) {
  const history = normalizedClassHistory(character);
  if (history) return [...new Set(history)];
  const raw = Array.isArray(character.classOrder) ? character.classOrder : [];
  const order = [];
  for (const item of raw) {
    const key = canonicalClassKey(item);
    if (key && levels[key] && !order.includes(key)) order.push(key);
  }
  const primary = canonicalClassKey(character.class);
  if (primary && levels[primary] && !order.includes(primary)) order.unshift(primary);
  for (const key of Object.keys(levels)) if (!order.includes(key)) order.push(key);
  return order;
}

function validateClassOrder(character, levels) {
  const totalLevel = Object.values(levels).reduce((sum, value) => sum + value, 0);
  const history = normalizedClassHistory(character);
  const primary = canonicalClassKey(character.class);
  if (Object.keys(levels).length > 1 && !history) {
    return ["Çoklu sınıfta her karakter seviyesi için hangi sınıfın alındığını classHistory alanında saklamalısın."];
  }
  if (history && history.length !== totalLevel) return ["classHistory uzunluğu toplam sınıf seviyesiyle aynı olmalı."];
  if (history) {
    const historyOrder = [...new Set(history)];
    if (historyOrder.length !== Object.keys(levels).length || historyOrder.some(key => !Object.prototype.hasOwnProperty.call(levels, key))) {
      return ["classHistory içindeki sınıflar classLevels ile birebir eşleşmeli."];
    }
    if (Object.keys(levels).length > 1) {
      const rawOrder = Array.isArray(character.classOrder) ? character.classOrder.map(canonicalClassKey) : [];
      if (rawOrder.length !== historyOrder.length || rawOrder.some((key, index) => key !== historyOrder[index])) {
        return ["classOrder, classHistory içindeki ilk edinim sırasıyla aynı olmalı."];
      }
    }
  }
  const order = classOrderOf(character, levels);
  if (Object.keys(levels).length > 1) {
    if (!Array.isArray(character.classOrder) || order.length !== Object.keys(levels).length || order.some(key => !Object.prototype.hasOwnProperty.call(levels, key))) {
      return ["Çoklu sınıf sırası, classLevels içindeki her sınıfı tam bir kez içermeli."];
    }
    if (!primary || order[0] !== primary || history?.[0] !== primary) {
      return ["classHistory ilk seviyesi ve classOrder ilk sınıfı ilk alınan sınıf olmalı; ana sınıf sonradan değiştirilemez."];
    }
  }
  return [];
}
function getClassDefinition(catalog, key) {
  const definition = catalog.classes?.[key];
  if (!definition) throw new RangeError("Katalogda sınıf bulunamadı: " + key);
  return definition;
}

function getSubclassSelection(character, key, primaryKey) {
  const classChoice = character.classChoices?.[key] ?? {};
  const scoped = character.subclasses?.[key] ?? classChoice.subclass ?? classChoice.subclassName ?? classChoice.subclassId;
  if (scoped) return scoped;
  if (key === primaryKey) return character.subclass ?? character.subclassName ?? null;
  return null;
}

function resolveSubclass(definition, selection) {
  if (!selection) return null;
  const rawSelection = typeof selection === "object" ? (selection.name ?? selection.id ?? selection.shortName) : selection;
  const needle = normalizeText(rawSelection);
  const canonicalNeedle = SUBCLASS_NAME_ALIASES[needle] ?? needle;
  return (definition.subclasses ?? []).find(item => {
    const names = [item.name, item.shortName, slug(item.name), slug(item.shortName)];
    return names.some(name => {
      const candidate = normalizeText(name);
      return candidate === needle || candidate === canonicalNeedle || slug(candidate) === slug(canonicalNeedle);
    });
  }) ?? null;
}

function cleanColumnLabel(value) {
  const raw = String(value ?? "");
  const match = raw.match(/\{@filter\s+([^|}]+)/);
  return normalizeText(match ? match[1] : raw.replace(/\{@[^}]*\}/g, ""));
}

function tableValue(definition, groupIndex, columnIndex, level) {
  const row = definition.classTableGroups?.[groupIndex]?.rows?.[level - 1];
  return Array.isArray(row) ? row[columnIndex] : null;
}

function findColumn(definition, groupIndex, matcher) {
  const labels = definition.classTableGroups?.[groupIndex]?.colLabels ?? [];
  return labels.findIndex(label => matcher.test(cleanColumnLabel(label)));
}

function numericTableValue(value) {
  if (typeof value === "number" && Number.isFinite(value)) return value;
  if (value && typeof value === "object" && ["bonus", "bonusSpeed"].includes(value.type)) {
    return numericTableValue(value.value);
  }
  const parsed = Number(String(value ?? "").replace(/,/g, "").trim());
  return Number.isFinite(parsed) ? parsed : null;
}

function diceTableValue(value) {
  const roll = value?.toRoll?.[0];
  if (value?.type !== "dice" || !roll) return null;
  return { count: toInteger(roll.number, 0), die: toInteger(roll.faces, 0) };
}

function extractSlots(definition, groupIndex, level) {
  const row = definition.classTableGroups?.[groupIndex]?.rows?.[level - 1];
  if (!Array.isArray(row)) return [];
  return row.map(value => numericTableValue(value) ?? 0);
}

function tableResource(definition, groupIndex, columnIndex, level, fallback = null) {
  if (columnIndex < 0) return fallback;
  return numericTableValue(tableValue(definition, groupIndex, columnIndex, level)) ?? fallback;
}

function buildClassResources(key, definition, level, abilityScores, subclass, proficiency = 2) {
  const resources = {};
  const add = (id, max, recharge, details = {}) => {
    if (max === null || max === undefined || max <= 0) return;
    resources[id] = { max, current: max, recharge, ...details };
  };
  const chaMod = abilityModifier(abilityScores.charisma);
  const table = (group, column, fallback = null) => tableResource(definition, group, column, level, fallback);

  if (key === "barbarian") {
    const rawRageCount = tableValue(definition, 0, 0, level);
    const rageDamage = table(0, 1, 2);
    if (String(rawRageCount).toLocaleLowerCase("tr-TR") === "unlimited") {
      resources.rage = { max: null, current: null, recharge: "long_rest", unlimited: true, damageBonus: rageDamage };
    } else {
      add("rage", numericTableValue(rawRageCount) ?? 2, "long_rest", { damageBonus: rageDamage });
    }
  }
  if (key === "bard") {
    add("bardic_inspiration", Math.max(1, chaMod), level >= 5 ? "short_or_long_rest" : "long_rest", {
      die: level >= 15 ? "d12" : level >= 10 ? "d10" : level >= 5 ? "d8" : "d6"
    });
  }
  if (key === "druid" && level >= 2) {
    add("wild_shape", 2, "short_or_long_rest", {
      maxChallengeRating: level >= 8 ? 1 : level >= 4 ? 0.5 : 0.25,
      canFly: level >= 8
    });
  }
  if (key === "fighter") {
    add("second_wind", 1, "short_or_long_rest");
    if (level >= 2) add("action_surge", level >= 17 ? 2 : 1, "short_or_long_rest");
    if (level >= 9) add("indomitable", level >= 17 ? 3 : level >= 13 ? 2 : 1, "long_rest");
    if (subclass && normalizeText(subclass.name).includes("savas ustadi")) {
      add("superiority_dice", level >= 15 ? 6 : level >= 7 ? 5 : 4, "short_or_long_rest", {
        die: level >= 18 ? "d12" : level >= 10 ? "d10" : "d8"
      });
    }
  }
  if (key === "monk" && level >= 2) {
    add("ki", level, "short_or_long_rest", {
      saveDc: 8 + proficiency + abilityModifier(abilityScores.wisdom)
    });
  }
  if (key === "paladin") {
    add("lay_on_hands", level * 5, "long_rest");
    add("divine_sense", Math.max(1, 1 + chaMod), "long_rest");
  }
  if (key === "sorcerer") {
    const points = table(0, 0, level);
    add("sorcery_points", points, "long_rest");
  }
  if (key === "warlock") {
    const count = table(0, 2, 1);
    // Kanguen stores the slot level as a spell-filter link, not a number.
    // 2014 Pact Magic reaches levels 1, 2, 3, 4, then 5 at Warlock levels 1, 3, 5, 7, 9.
    const slotLevel = Math.min(5, Math.ceil(level / 2));
    add("pact_slots", count, "short_or_long_rest", { slotLevel });
  }
  if (key === "wizard") add("arcane_recovery", 1, "long_rest", { spellLevelsRecoverable: Math.ceil(level / 2) });

  return resources;
}

function spellSlotGroup(definition, config) {
  if (config.pact) return null;
  if (Number.isInteger(config.slots)) return config.slots;
  return definition.classTableGroups?.findIndex(group => {
    const title = normalizeText(group.title);
    const labels = (group.colLabels ?? []).map(cleanColumnLabel);
    return title.includes("buyu") && labels.length >= 4;
  }) ?? -1;
}

function classSpellcasting(key, definition, level, subclass, abilityScores, proficiencyBonus) {
  const config = SPELLCASTING[key];
  if (!config) return null;
  if (config.subclass && (!subclass || !config.subclass.some(name =>
    normalizeText(name) === normalizeText(subclass.name) ||
    normalizeText(name) === normalizeText(subclass.shortName)))) return null;

  const readPair = pair => pair ? numericTableValue(tableValue(definition, pair[0], pair[1], level)) : null;
  const cantripsKnown = readPair(config.cantrips);
  const spellsKnown = readPair(config.known);
  const abilityScore = toInteger(abilityScores[config.ability], 10);
  const modifier = abilityModifier(abilityScore);
  let slots = [];
  let pactSlots = null;

  if (config.pact) {
    pactSlots = {
      count: tableResource(definition, 0, 2, level, 1),
      level: Math.min(5, Math.ceil(level / 2))
    };
  } else {
    const group = spellSlotGroup(definition, config);
    if (group !== null && group >= 0) slots = extractSlots(definition, group, level);
  }

  let preparedLimit = null;
  if (config.mode === "prepared") {
    if (key === "paladin") preparedLimit = Math.max(1, Math.floor(level / 2) + modifier);
    else preparedLimit = Math.max(1, level + modifier);
  }
  const result = {
    ability: config.ability,
    abilityModifier: modifier,
    spellSaveDc: 8 + proficiencyBonus + modifier,
    spellAttackBonus: proficiencyBonus + modifier,
    cantripsKnown,
    spellsKnown,
    preparedLimit,
    slots,
    pactSlots,
    mode: config.mode
  };
  if (config.points) result.sorceryPoints = readPair(config.points);
  return result;
}

function getClassFeatures(key, definition, level, subclass) {
  const features = [];
  for (let classLevel = 1; classLevel <= level; classLevel++) {
    const classLevelEntry = definition.classFeatures?.[classLevel - 1] ?? [];
    const atLevel = Array.isArray(classLevelEntry) ? classLevelEntry : (classLevelEntry.features ?? []);
    for (const feature of atLevel) {
      features.push({
        id: key + ":" + classLevel + ":" + slug(feature.name),
        classKey: key, classLevel, source: "class", name: feature.name,
        data: feature
      });
    }
    const subclassIndex = (definition.subclassFeatureLevels ?? []).indexOf(classLevel);
    if (subclass && subclassIndex >= 0) {
      const subclassEntries = subclass.subclassFeatures?.[subclassIndex] ?? [];
      for (let index = 0; index < subclassEntries.length; index++) {
        const feature = subclassEntries[index];
        features.push({
          id: key + ":" + classLevel + ":" + slug(subclass.name) + ":" + index,
          classKey: key, classLevel, source: "subclass",
          subclass: subclass.name, name: feature.name ?? null, data: feature
        });
      }
    }
  }
  return features;
}

function deriveAsiBonuses(character) {
  const stored = character.asiBonuses && typeof character.asiBonuses === "object" ? character.asiBonuses : null;
  const choices = Array.isArray(character.asiChoices) ? character.asiChoices : [];
  if (choices.length === 0) return stored ?? { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 };
  const bonuses = { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 };
  for (const choice of choices) {
    if (choice.type === "feat") {
      const featAbility = normalizeAbility(choice.featAbility);
      if (featAbility) {
        const short = ({ strength: "str", dexterity: "dex", constitution: "con", intelligence: "int", wisdom: "wis", charisma: "cha" })[featAbility];
        bonuses[short] += 1;
      }
      continue;
    }
    if (choice.type !== "ability") continue;
    const first = normalizeAbility(choice.abilityA ?? choice.ability);
    const second = normalizeAbility(choice.abilityB);
    if (!first) continue;
    const shortFirst = ({ strength: "str", dexterity: "dex", constitution: "con", intelligence: "intelligence", wisdom: "wis", charisma: "cha" })[first];
    const keyFirst = shortFirst === "intelligence" ? "int" : shortFirst;
    if (choice.mode === "plus1two") {
      bonuses[keyFirst] += 1;
      if (second && second !== first) {
        const shortSecond = ({ strength: "str", dexterity: "dex", constitution: "con", intelligence: "int", wisdom: "wis", charisma: "cha" })[second];
        bonuses[shortSecond === "intelligence" ? "int" : shortSecond] += 1;
      }
    } else bonuses[keyFirst] += 2;
  }
  return bonuses;
}

function getAbilityBonuses(character, levels, order) {
  const hasBaseScores = Boolean(character.baseAbilityScores);
  const base = character.baseAbilityScores ?? character.abilityScores ?? {};
  // Legacy records without baseAbilityScores already contain final scores.
  // Do not add racial/ASI bonuses to them a second time.
  const racial = hasBaseScores ? (character.racialBonuses ?? {}) : {};
  const asi = hasBaseScores ? deriveAsiBonuses(character) : {};
  const classBonuses = { strength: 0, dexterity: 0, constitution: 0, intelligence: 0, wisdom: 0, charisma: 0 };
  if ((levels.barbarian ?? 0) >= 20) {
    classBonuses.strength += 4;
    classBonuses.constitution += 4;
  }
  const result = {};
  for (const ability of Object.keys(classBonuses)) {
    const short = ({ strength: "str", dexterity: "dex", constitution: "con", intelligence: "int", wisdom: "wis", charisma: "cha" })[ability];
    result[ability] = toInteger(base[ability] ?? base[short], 10) +
      toInteger(racial[ability] ?? racial[short], 0) +
      toInteger(asi[ability] ?? asi[short], 0) +
      classBonuses[ability];
  }
  return { scores: result, classBonuses };
}

function getHitDice(levels, order, catalog) {
  const byDie = {};
  for (const key of order) {
    const faces = getClassDefinition(catalog, key).hitDie;
    byDie[faces] = (byDie[faces] ?? 0) + levels[key];
  }
  return Object.fromEntries(Object.entries(byDie).sort((a, b) => Number(a[0]) - Number(b[0]))
    .map(([die, count]) => ["d" + die, count]));
}

function calculateMaxHp(levels, order, abilityScores, character, context = {}) {
  const effectiveScores = context.effectiveAbilityScores ?? {};
  const constitutionScore = toInteger(
    effectiveScores.constitution ?? effectiveScores.con,
    abilityScores.constitution
  );
  const constitutionModifier = abilityModifier(constitutionScore);
  const totalLevel = Object.values(levels).reduce((sum, value) => sum + value, 0);
  let total = 0;
  const gains = Array.isArray(character.hpGains) ? character.hpGains : [];
  let classLevelOrdinal = 0;
  for (const key of order) {
    const definition = character._catalog.classes[key];
    const die = definition.hitDie;
    for (let classLevel = 1; classLevel <= levels[key]; classLevel++) {
      classLevelOrdinal++;
      let dieValue;
      if (classLevelOrdinal === 1) {
        dieValue = die;
      } else {
        const entry = gains.find(item => item.classKey === key && item.classLevel === classLevel);
        if (entry && entry.mode === "roll") {
          const roll = toInteger(entry.roll, -1);
          if (roll < 1 || roll > die) throw new RangeError("Geçersiz HP zarı: " + key + " " + classLevel);
          dieValue = roll;
        } else {
          dieValue = Math.floor(die / 2) + 1;
        }
      }
      total += Math.max(1, dieValue + constitutionModifier);
    }
  }
  const classHitPointTotal = total;
  const race = normalizeText(character.race);
  const variant = normalizeText(character.raceVariant ?? character.subrace);
  const racialBonus = race === "hill dwarf" || (race === "dwarf" && (variant === "hill" || variant === "hill dwarf" || variant === ""))
    ? totalLevel
    : 0;
  total += racialBonus;

  const featChoices = [
    ...(Array.isArray(character.featChoices) ? character.featChoices : []),
    ...(Array.isArray(character.asiChoices) ? character.asiChoices.filter(choice => choice?.type === "feat") : [])
  ];
  const hasTough = featChoices.some(choice => {
    const identifiers = [choice?.featId, choice?.id, choice?.legacyId, choice?.featName, choice?.name];
    return identifiers.some(identifier => {
      const normalized = normalizeText(identifier);
      return normalized === "cetin" || normalized === "tough" || normalized === "feat phb 2014 tough";
    });
  });
  const toughBonus = hasTough ? totalLevel * 2 : 0;
  total += toughBonus;

  const rawInventoryBonus = Number(context.inventoryActiveBonuses?.maxHpPerLevelBonus ?? 0);
  const inventoryPerLevelBonus = Number.isFinite(rawInventoryBonus) ? Math.max(0, rawInventoryBonus) : 0;
  const inventoryBonus = inventoryPerLevelBonus * totalLevel;
  total += inventoryBonus;

  return {
    maxHp: Math.max(1, total),
    constitutionScore,
    constitutionModifier,
    classHitPointTotal,
    racialBonus,
    toughBonus,
    inventoryBonus,
    totalLevel
  };
}

function effectiveCasterLevel(levels, order, subclasses) {
  let total = 0;
  for (const key of order) {
    const level = levels[key];
    if (MULTICLASS_CASTER.full.has(key)) total += level;
    else if (MULTICLASS_CASTER.half.has(key)) total += Math.floor(level / 2);
    else if (MULTICLASS_CASTER.third.has(key)) {
      const sub = subclasses[key];
      const canCastThird = key === "fighter"
        ? normalizeText(sub?.name).includes("eldritch") || normalizeText(sub?.shortName).includes("eldritch")
        : normalizeText(sub?.name).includes("arcane hile") || normalizeText(sub?.shortName).includes("arcane trickster");
      if (canCastThird) total += Math.floor(level / 3);
    }
  }
  return Math.min(20, total);
}

function buildSpellcasting(levels, order, subclasses, abilityScores, proficiencyBonus, character, catalog) {
  const byClass = {};
  for (const key of order) {
    const def = getClassDefinition(catalog, key);
    const level = levels[key];
    const projection = classSpellcasting(key, def, level, subclasses[key], abilityScores, proficiencyBonus);
    if (projection) byClass[key] = projection;
  }
  const effectiveLevel = effectiveCasterLevel(levels, order, subclasses);
  const multiclassSlots = order.length > 1 && effectiveLevel > 0
    ? catalog.progression.multiclassSpellSlots[effectiveLevel - 1]?.slots ?? []
    : null;
  return {
    byClass,
    effectiveCasterLevel: order.length > 1 ? effectiveLevel : null,
    multiclassSlots,
    pactMagic: byClass.warlock?.pactSlots ?? null
  };
}

function preserveResourceCurrent(resource, character, resourceId) {
  if (resource.unlimited || resource.max === null) return resource;
  const previous = character.classResources?.[resourceId] ?? character.resources?.[resourceId];
  if (!previous || !Number.isFinite(Number(previous.current))) return resource;
  return { ...resource, current: Math.max(0, Math.min(resource.max, Number(previous.current))) };
}

function expectedAsiChoices(levels, order) {
  const expected = [];
  for (const key of order) {
    for (const classLevel of ASI_LEVELS[key]) {
      if (classLevel <= levels[key]) expected.push({ classKey: key, classLevel });
    }
  }
  return expected;
}

function readChoiceClass(choice, primary) {
  return canonicalClassKey(choice.classKey ?? choice.class ?? primary);
}

function characterLevelForClassLevel(history, classKey, classLevel) {
  if (!Array.isArray(history)) return null;
  let seen = 0;
  for (let index = 0; index < history.length; index++) {
    if (history[index] !== classKey) continue;
    seen++;
    if (seen === classLevel) return index + 1;
  }
  return null;
}

function validateChoices(character, levels, order, subclasses, scores, classHistory) {
  const errors = [];
  const pendingChoices = [];
  const asiChoices = Array.isArray(character.asiChoices) ? character.asiChoices : [];
  const seen = new Set();
  const expected = expectedAsiChoices(levels, order);
  for (const slot of expected) {
    const choice = asiChoices.find(item =>
      readChoiceClass(item, order[0]) === slot.classKey &&
      toInteger(item.classLevel ?? item.level, -1) === slot.classLevel
    );
    if (!choice) {
      pendingChoices.push({
        type: "asi_or_feat", ...slot,
        characterLevel: characterLevelForClassLevel(classHistory, slot.classKey, slot.classLevel)
      });
      continue;
    }
    const id = slot.classKey + ":" + slot.classLevel;
    if (seen.has(id)) errors.push("Aynı sınıf seviyesi için birden fazla ASI/hüner seçimi var: " + id);
    seen.add(id);
    if (choice.type === "ability") {
      const mode = choice.mode ?? "plus2";
      const a = normalizeAbility(choice.abilityA ?? choice.ability);
      const b = normalizeAbility(choice.abilityB);
      if (!a) errors.push("Yetenek artışı için geçersiz özellik: " + id);
      else if (mode === "plus2") {
        if ((scores[a] ?? 10) > (slot.classKey === "barbarian" && slot.classLevel === 20 && ["strength", "constitution"].includes(a) ? 22 : 18)) {
          errors.push("Yetenek skoru ASI ile izin verilen üst sınırı aşabilir: " + a);
        }
      } else if (mode === "plus1two") {
        if (!b || a === b) errors.push("İki +1 seçimi iki farklı yetenek gerektirir: " + id);
      } else errors.push("ASI modu plus2 veya plus1two olmalı: " + id);
    } else if (choice.type === "feat") {
      if (!String(choice.featName ?? choice.feat ?? "").trim()) errors.push("Hüner seçiminin adı eksik: " + id);
    } else errors.push("ASI/hüner seçimi type alanı ability veya feat olmalı: " + id);
  }

  for (const key of order) {
    const def = getClassDefinition(character._catalog, key);
    const level = levels[key];
    const unlock = def.subclassFeatureLevels?.[0] ?? null;
    const rawSubclass = getSubclassSelection(character, key, order[0]);
    if (rawSubclass && !subclasses[key]) errors.push("Bu sınıf için geçersiz alt sınıf seçimi: " + key + " / " + rawSubclass);
    if (unlock && level >= unlock && !subclasses[key]) {
      pendingChoices.push({
        type: "subclass", classKey: key, classLevel: unlock,
        characterLevel: characterLevelForClassLevel(classHistory, key, unlock)
      });
    }

    if (key === "rogue") {
      // Rogue class-skill choices are limited to the 11 PHB options.
      // Expertise may select any of the 18 skills, provided the character is already proficient.
      const allowedClassSkills = new Set([
        "acrobatics", "athletics", "deception", "insight", "intimidation",
        "investigation", "perception", "performance", "persuasion",
        "sleight_of_hand", "stealth"
      ]);
      const allowedExpertiseSkills = new Set([
        "acrobatics", "animal_handling", "arcana", "athletics", "deception",
        "history", "insight", "intimidation", "investigation", "medicine",
        "nature", "perception", "performance", "persuasion", "religion",
        "sleight_of_hand", "stealth", "survival"
      ]);
      const classSkills = Array.isArray(character.classSkillProficiencies)
        ? character.classSkillProficiencies : [];
      const priorSkills = Array.isArray(character.backgroundSkillProficiencies)
        ? character.backgroundSkillProficiencies : [];
      const legacySkills = Array.isArray(character.skillProficiencies)
        ? character.skillProficiencies : [];
      const humanSkill = character.humanSkill ? [character.humanSkill] : [];
      const validProficiencies = new Set([...priorSkills, ...legacySkills, ...humanSkill, ...classSkills]);
      const choices = character.classChoices?.rogue ?? {};
      const expertise = Array.isArray(choices.expertise) ? choices.expertise : [];
      if (classSkills.some(skill => typeof skill !== "string" || !allowedClassSkills.has(skill))) {
        errors.push("Düzenbaz sınıf becerileri 2014 PHB listesindeki beceri kimliklerinden oluşmalıdır.");
      }
      if (new Set(classSkills).size !== classSkills.length) {
        errors.push("Düzenbazın dört sınıf becerisi birbirinden farklı olmalıdır.");
      }
      if (classSkills.some(skill => priorSkills.includes(skill) || legacySkills.includes(skill) || humanSkill.includes(skill))) {
        errors.push("Düzenbaz sınıf becerisi geçmiş, ırk veya başka bir kaynaktan gelen mevcut yetkinlikle çakışıyor.");
      }
      if (classSkills.length !== 4) {
        pendingChoices.push({
          type: "rogue_class_skills", classKey: key, classLevel: 1,
          characterLevel: characterLevelForClassLevel(classHistory, key, 1),
          expected: 4, selected: classSkills.length
        });
      }
      if (expertise.some(skill => typeof skill !== "string" || !allowedExpertiseSkills.has(skill))) {
        errors.push("Düzenbaz Uzmanlık seçimleri 2014 PHB beceri listesinden olmalıdır.");
      }
      if (new Set(expertise).size !== expertise.length) {
        errors.push("Düzenbaz aynı beceride Uzmanlığı birden fazla kez seçemez.");
      }
      if (expertise.some(skill => !validProficiencies.has(skill))) {
        errors.push("Uzmanlık yalnızca karakterin zaten yetkin olduğu bir beceriye uygulanabilir.");
      }
      // Expertise is a two-step feature: two choices at Rogue 1, then two
      // additional choices at Rogue 6. Only the reached milestone is blocking.
      if (expertise.length > 4) {
        errors.push("Düzenbazın toplam Uzmanlık seçimi dört beceriyi aşamaz.");
      } else if (expertise.length < 2) {
        pendingChoices.push({
          type: "rogue_expertise", classKey: key, classLevel: 1,
          characterLevel: characterLevelForClassLevel(classHistory, key, 1),
          expected: 2, selected: expertise.length
        });
      } else if (level >= 6 && expertise.length < 4) {
        pendingChoices.push({
          type: "rogue_expertise", classKey: key, classLevel: 6,
          characterLevel: characterLevelForClassLevel(classHistory, key, 6),
          expected: 4, selected: expertise.length
        });
      }
    }

    if (key === "sorcerer") {
      const classChoices = character.classChoices?.sorcerer ?? {};
      const metamagic = Array.isArray(classChoices.metamagic) ? classChoices.metamagic : [];
      const expectedMetamagic = level >= 17 ? 4 : level >= 10 ? 3 : level >= 3 ? 2 : 0;
      if (metamagic.length !== expectedMetamagic) {
        if (expectedMetamagic > 0) pendingChoices.push({
          type: "metamagic", classKey: key, classLevel: level,
          characterLevel: characterLevelForClassLevel(classHistory, key, level),
          expected: expectedMetamagic, selected: metamagic.length
        });
      }
      if (new Set(metamagic).size !== metamagic.length) errors.push("Aynı Metabüyü seçeneği birden fazla kez seçilemez.");
    }

    if (key === "warlock") {
      const classChoices = character.classChoices?.warlock ?? {};
      if (level >= 3 && !classChoices.pactBoon) pendingChoices.push({
        type: "pact_boon", classKey: key, classLevel: 3,
        characterLevel: characterLevelForClassLevel(classHistory, key, 3)
      });
      const expectedInvocations = numericTableValue(tableValue(def, 0, 4, level)) ?? 0;
      const invocations = Array.isArray(classChoices.invocations) ? classChoices.invocations : [];
      if (invocations.length !== expectedInvocations) {
        pendingChoices.push({
          type: "eldritch_invocations", classKey: key, classLevel: level,
          characterLevel: characterLevelForClassLevel(classHistory, key, level),
          expected: expectedInvocations, selected: invocations.length
        });
      }
      if (new Set(invocations).size !== invocations.length) errors.push("Aynı Esrarengiz Çağrı birden fazla kez seçilemez.");
      if (invocations.includes("thirsting_blade") && classChoices.pactBoon !== "blade") {
        errors.push("Thirsting Blade için Kılıç Ahdi seçilmiş olmalı.");
      }
    }
  }

  return { errors, pendingChoices };
}

function validateMulticlassEntryProficiencies(catalog, character, order, totalLevel) {
  const proficiencies = {};
  const errors = [];
  const pendingChoices = [];
  const rawChoices = character.multiclassProficiencyChoices && typeof character.multiclassProficiencyChoices === "object"
    ? character.multiclassProficiencyChoices : {};

  const history = normalizedClassHistory(character) ?? Array(totalLevel).fill(order[0]);
  for (const key of order.slice(1)) {
    const definition = getClassDefinition(catalog, key);
    const rule = MULTICLASS_ENTRY_PROFICIENCIES[key] ?? {};
    const choice = rawChoices[key] && typeof rawChoices[key] === "object" && !Array.isArray(rawChoices[key])
      ? rawChoices[key] : {};
    const entryCharacterLevel = characterLevelForClassLevel(history, key, 1) ?? totalLevel;
    const grant = {
      armor: [...(rule.armor ?? [])],
      shields: rule.shields === true,
      weapons: [...(rule.weapons ?? [])],
      tools: [...(rule.tools ?? [])],
      restrictions: [...(rule.restrictions ?? [])],
      skills: [],
      instruments: []
    };

    if (rule.skillCount) {
      const selectedSkill = String(choice.skill ?? "").trim();
      const skillOptions = Array.isArray(definition.startingProficiencies?.skills?.from)
        ? definition.startingProficiencies.skills.from : [];
      const matchedSkill = skillOptions.find(option => normalizeText(option) === normalizeText(selectedSkill));
      if (!selectedSkill) {
        pendingChoices.push({
          type: "multiclass_proficiencies", classKey: key, classLevel: 1,
          characterLevel: entryCharacterLevel, requiredSkills: rule.skillCount,
          selectedSkills: 0, requiredInstruments: rule.instrumentCount ?? 0,
          selectedInstruments: 0
        });
      } else if (!matchedSkill) {
        errors.push("Çoklu sınıf giriş becerisi bu sınıfın 2014 beceri listesinden seçilmeli: " + key);
      } else {
        grant.skills.push(matchedSkill);
      }
    }

    if (rule.instrumentCount) {
      const instrument = normalizeText(choice.instrument).replace(/\s+/g, "_");
      if (!instrument) {
        const pending = pendingChoices.find(item => item.classKey === key && item.type === "multiclass_proficiencies");
        if (pending) {
          pending.requiredInstruments = rule.instrumentCount;
        } else {
          pendingChoices.push({
            type: "multiclass_proficiencies", classKey: key, classLevel: 1,
            characterLevel: entryCharacterLevel, requiredSkills: rule.skillCount ?? 0,
            selectedSkills: grant.skills.length, requiredInstruments: rule.instrumentCount,
            selectedInstruments: 0
          });
        }
      } else if (!MULTICLASS_MUSICAL_INSTRUMENTS.has(instrument)) {
        errors.push("Ozan çoklu sınıf girişinde 2014 müzik enstrümanları listesinden bir enstrüman seçmeli.");
      } else {
        grant.instruments.push(instrument);
      }
    }

    proficiencies[key] = grant;
  }

  return { proficiencies, errors, pendingChoices };
}

function abilityScoresBeforeHistoryStep(character, history, stepCount) {
  const hasBaseScores = Boolean(character.baseAbilityScores);
  const base = character.baseAbilityScores ?? character.abilityScores ?? {};
  const racial = hasBaseScores ? (character.racialBonuses ?? {}) : {};
  const scores = {};
  for (const [longName, shortName] of [["strength", "str"], ["dexterity", "dex"], ["constitution", "con"], ["intelligence", "int"], ["wisdom", "wis"], ["charisma", "cha"]]) {
    scores[longName] = toInteger(base[longName] ?? base[shortName], 10) + toInteger(racial[longName] ?? racial[shortName], 0);
  }
  const seenLevels = {};
  const choices = hasBaseScores && Array.isArray(character.asiChoices) ? character.asiChoices : [];
  for (let index = 0; index < stepCount; index++) {
    const key = history[index];
    const classLevel = (seenLevels[key] ?? 0) + 1;
    seenLevels[key] = classLevel;
    if (key === "barbarian" && classLevel === 20) { scores.strength += 4; scores.constitution += 4; }
    if (!ASI_LEVELS[key].includes(classLevel)) continue;
    const choice = choices.find(item => readChoiceClass(item, history[0]) === key && toInteger(item.classLevel ?? item.level, -1) === classLevel);
    if (!choice) continue;
    if (choice.type === "ability") {
      const first = normalizeAbility(choice.abilityA ?? choice.ability);
      const second = normalizeAbility(choice.abilityB);
      if (!first) continue;
      const mode = choice.mode ?? "plus2";
      scores[first] += mode === "plus1two" ? 1 : 2;
      if (mode === "plus1two" && second && second !== first) scores[second] += 1;
    } else if (choice.type === "feat") {
      const featAbility = normalizeAbility(choice.featAbility);
      if (featAbility) scores[featAbility] += 1;
    }
  }
  return scores;
}

function validateMulticlassPrerequisitesAtEntry(catalog, character, levels) {
  const history = normalizedClassHistory(character);
  if (!history || Object.keys(levels).length <= 1) return [];
  if (!character.baseAbilityScores || typeof character.baseAbilityScores !== "object" ||
      Array.isArray(character.baseAbilityScores)) {
    return ["Çoklu sınıfın tarihsel önkoşullarını doğrulamak için temel özellik puanları zorunludur; son hesaplanmış puanlarla geçmişe dönük karar verilemez."];
  }
  const errors = [];
  const acquired = [];
  for (let index = 0; index < history.length; index++) {
    const nextClass = history[index];
    if (acquired.includes(nextClass)) continue;
    if (acquired.length > 0) {
      const scores = abilityScoresBeforeHistoryStep(character, history, index);
      for (const key of [...acquired, nextClass]) {
        const prerequisites = catalog.progression.multiclassPrerequisites?.[key] ?? [];
        if (!prerequisites.length) continue;
        const valid = prerequisites.some(option => option.every(requirement => scores[requirement.ability] >= requirement.minimum));
        if (!valid) errors.push("Çoklu sınıfa giriş anında önkoşullar karşılanmıyor: " + key);
      }
    }
    acquired.push(nextClass);
  }
  return errors;
}
function findExtraAttackFeatureName(value) {
  if (!value || typeof value !== "object") return null;
  if (Array.isArray(value)) {
    for (const item of value) {
      const found = findExtraAttackFeatureName(item);
      if (found) return found;
    }
    return null;
  }
  if (typeof value.name === "string" &&
      normalizeText(value.name).startsWith("extra saldiri")) {
    return value.name;
  }
  for (const [key, child] of Object.entries(value)) {
    if (key === "name") continue;
    const found = findExtraAttackFeatureName(child);
    if (found) return found;
  }
  return null;
}

function normalizeAbility(value) {
  const raw = normalizeText(value);
  const map = {
    str: "strength", kuvvet: "strength", strength: "strength",
    dex: "dexterity", ceviklik: "dexterity", dexterity: "dexterity",
    con: "constitution", dayaniklilik: "constitution", constitution: "constitution",
    int: "intelligence", zeka: "intelligence", intelligence: "intelligence",
    wis: "wisdom", akil: "wisdom", wisdom: "wisdom",
    cha: "charisma", karizma: "charisma", charisma: "charisma"
  };
  return map[raw] ?? null;
}

export function xpLevelForXp(catalog, xp) {
  const value = toInteger(xp, 0);
  if (value < 0) throw new RangeError("XP negatif olamaz.");
  const thresholds = catalog.progression.xpThresholds;
  let level = 1;
  for (let index = 0; index < thresholds.length; index++) {
    if (value >= thresholds[index]) level = index + 1;
    else break;
  }
  return Math.min(20, level);
}

export function proficiencyBonus(catalog, totalLevel) {
  const level = toInteger(totalLevel, 0);
  if (level < 1 || level > 20) throw new RangeError("Toplam karakter seviyesi 1–20 arasında olmalı.");
  return catalog.progression.proficiencyBonuses[level - 1];
}

export function deriveCharacterProgression(catalog, inputCharacter, derivedContext = {}) {
  requireObject(catalog, "Sınıf kataloğu");
  const character = { ...requireObject(inputCharacter, "Karakter") };
  const calculationContext = requireObject(derivedContext ?? {}, "Türetilmiş hesaplama bağlamı");
  Object.defineProperty(character, "_catalog", { value: catalog, enumerable: false });
  const levels = readClassLevels(character);
  const order = classOrderOf(character, levels);
  const classOrderErrors = validateClassOrder(character, levels);
  const totalLevel = order.reduce((sum, key) => sum + levels[key], 0);
  if (totalLevel < 1 || totalLevel > 20) throw new RangeError("Sınıf seviyeleri toplamı 1–20 arasında olmalı.");

  const xp = character.xp === undefined || character.xp === null ? null : toInteger(character.xp, -1);
  const xpLevel = xp === null ? totalLevel : xpLevelForXp(catalog, xp);
  const primary = order[0];
  const ability = getAbilityBonuses(character, levels, order);
  const pb = proficiencyBonus(catalog, totalLevel);
  const subclasses = {};
  const classes = {};
  const allFeatures = [];
  let unarmoredDefenseSource = null;

  for (const key of order) {
    const definition = getClassDefinition(catalog, key);
    const selected = getSubclassSelection(character, key, primary);
    subclasses[key] = resolveSubclass(definition, selected);
    const level = levels[key];
    let features = getClassFeatures(key, definition, level, subclasses[key]);
    if (unarmoredDefenseSource && (key === "barbarian" || key === "monk")) {
      features = features.filter(feature =>
        !["zirhsiz savunma", "unarmored defense"].includes(normalizeText(feature.name))
      );
    }
    allFeatures.push(...features);
    const resources = buildClassResources(key, definition, level, ability.scores, subclasses[key], pb);
    for (const [resourceId, resource] of Object.entries(resources)) {
      const fullId = key + "." + resourceId;
      resources[resourceId] = preserveResourceCurrent(resource, character, fullId);
    }
    const derived = {};
    if (key === "rogue") {
      derived.savingThrows = [
        ...(definition.savingThrows ?? []).map(code => ABILITY_CODES[code] ?? code),
        ...(level >= 15 ? ["wisdom"] : [])
      ];
      derived.sneakAttack = {
        dice: diceTableValue(tableValue(definition, 0, 0, level)),
        frequency: "once_per_turn",
        weaponRequirement: "finesse_or_ranged",
        qualifiesWithAdvantage: true,
        qualifiesWithAdjacentAlly: true,
        blockedByDisadvantage: true
      };
    }
    if (key === "monk") {
      derived.martialArts = { damageDie: diceTableValue(tableValue(definition, 0, 0, level)) };
      derived.unarmoredMovementBonusFeet = numericTableValue(tableValue(definition, 0, 2, level)) ?? 0;
      if (!unarmoredDefenseSource) {
        unarmoredDefenseSource = key;
        derived.unarmoredDefense = {
          abilityFormula: ["dexterity", "wisdom"],
          base: 10,
          armorAllowed: false,
          shieldAllowed: false
        };
      } else {
        derived.suppressedMulticlassFeatures = ["unarmored_defense"];
      }
    }
    if (key === "barbarian") {
      if (!unarmoredDefenseSource) {
        unarmoredDefenseSource = key;
        derived.unarmoredDefense = {
          abilityFormula: ["dexterity", "constitution"],
          base: 10,
          armorAllowed: false,
          shieldAllowed: true
        };
      } else {
        derived.suppressedMulticlassFeatures = ["unarmored_defense"];
      }
    }
    if (key === "warlock") {
      const invocationCount = tableResource(definition, 0, 4, level, 0);
      derived.eldritchInvocationsKnown = invocationCount;
      derived.mysticArcanum = {
        sixth: level >= 11, seventh: level >= 13, eighth: level >= 15, ninth: level >= 17
      };
    }
    classes[key] = {
      classLevel: level,
      name: definition.name,
      hitDie: definition.hitDie,
      savingThrows: [
        ...(key === primary ? (definition.savingThrows ?? []).map(code => ABILITY_CODES[code] ?? code) : []),
        ...(key === "rogue" && level >= 15 ? ["wisdom"] : [])
      ],
      subclass: subclasses[key]?.name ?? null,
      subclassSource: subclasses[key]?.source ?? null,
      asiLevels: ASI_LEVELS[key].filter(value => value <= level),
      features,
      derived,
      resources
    };
  }

  // 2014 multiclass rule: Extra Attack from different classes never stacks.
  // Fighter's higher-tier versions (3/4 attacks) remain stronger than the
  // ordinary two-attack feature granted by other classes.
  const extraAttackSources = allFeatures
    .map(feature => {
      // Some Kanguen subclass features store their named rule inside nested
      // entries rather than on the outer class-feature record.
      const name = findExtraAttackFeatureName(feature.data) ??
        (normalizeText(feature.name).startsWith("extra saldiri") ? feature.name : null);
      if (!name) return null;
      const tier = String(name).match(/\((\d+)\)\s*$/);
      return {
        classKey: feature.classKey,
        classLevel: feature.classLevel,
        attacks: tier ? Math.min(4, Number(tier[1]) + 1) : 2,
        featureId: feature.id
      };
    })
    .filter(Boolean);
  const warlockChoices = character.classChoices?.warlock ?? {};
  if ((levels.warlock ?? 0) >= 5) {
    const invocations = Array.isArray(warlockChoices.invocations) ? warlockChoices.invocations : [];
    if (warlockChoices.pactBoon === "blade" && invocations.includes("thirsting_blade")) {
      extraAttackSources.push({
        classKey: "warlock",
        classLevel: 5,
        attacks: 2,
        featureId: "warlock:invocation:thirsting_blade"
      });
    }
  }
  const extraAttackCount = extraAttackSources.length
    ? Math.max(...extraAttackSources.map(source => source.attacks))
    : 1;
  const hitDice = getHitDice(levels, order, catalog);
  const hitPointCalculation = calculateMaxHp(levels, order, ability.scores, character, calculationContext);
  const maxHp = hitPointCalculation.maxHp;
  const previousHp = toInteger(character.hp, maxHp);
  // 2014 rules increase the hit point maximum on level-up / CON modifier changes.
  // They do not restore current hit points; only clamp if the new maximum is lower.
  const currentHp = Math.max(0, Math.min(maxHp, previousHp));
  const spellcasting = buildSpellcasting(levels, order, subclasses, ability.scores, pb, character, catalog);
  const classHistory = normalizedClassHistory(character) ?? Array(totalLevel).fill(primary);
  const choiceValidation = validateChoices(character, levels, order, subclasses, ability.scores, classHistory);
  const multiclassProficiencyValidation = order.length > 1
    ? validateMulticlassEntryProficiencies(catalog, character, order, totalLevel)
    : { proficiencies: {}, errors: [], pendingChoices: [] };
  for (const [key, grants] of Object.entries(multiclassProficiencyValidation.proficiencies)) {
    if (classes[key]) classes[key].multiclassProficiencies = grants;
  }
  const pendingChoices = [...choiceValidation.pendingChoices, ...multiclassProficiencyValidation.pendingChoices];

  const resources = {};
  for (const [key, state] of Object.entries(classes)) {
    for (const [name, value] of Object.entries(state.resources)) resources[key + "." + name] = value;
  }

  // Channel Divinity uses do not stack between Cleric and Paladin in 2014 multiclassing.
  const clericLevel = levels.cleric ?? 0;
  const paladinLevel = levels.paladin ?? 0;
  if (clericLevel >= 2 || paladinLevel >= 3) {
    const clericUses = clericLevel >= 18 ? 3 : clericLevel >= 6 ? 2 : clericLevel >= 2 ? 1 : 0;
    const paladinUses = paladinLevel >= 3 ? 1 : 0;
    resources["shared.channel_divinity"] = preserveResourceCurrent({
      max: Math.max(clericUses, paladinUses),
      current: Math.max(clericUses, paladinUses),
      recharge: "short_or_long_rest",
      availableSources: [
        ...(clericLevel >= 2 ? ["cleric"] : []),
        ...(paladinLevel >= 3 ? ["paladin"] : [])
      ]
    }, character, "shared.channel_divinity");
  }

  const primaryDefinition = getClassDefinition(catalog, primary);
  const savingThrowProficiencies = [
    ...(primaryDefinition.savingThrows ?? []).map(code => ABILITY_CODES[code] ?? code)
  ];
  // Slippery Mind belongs to the Rogue class, not only to the primary class.
  // A multiclass character gains Wisdom save proficiency on Rogue class level 15.
  if ((levels.rogue ?? 0) >= 15 && !savingThrowProficiencies.includes("wisdom")) {
    savingThrowProficiencies.push("wisdom");
  }

  const errors = [...choiceValidation.errors, ...classOrderErrors, ...multiclassProficiencyValidation.errors];
  for (const [abilityName, score] of Object.entries(ability.scores)) {
    const cap = (levels.barbarian ?? 0) >= 20 && ["strength", "constitution"].includes(abilityName) ? 24 : 20;
    if (score > cap) errors.push(abilityName + " yetenek skoru " + cap + " üst sınırını aşıyor.");
  }
  if (xpLevel !== totalLevel) {
    errors.push("XP " + xp + " toplam " + xpLevel + ". seviye gerektiriyor; classLevels toplamı " + totalLevel + ".");
  }
  errors.push(...validateMulticlassPrerequisitesAtEntry(catalog, character, levels));

  const featureIds = new Set(allFeatures.map(feature => feature.id));
  return {
    schemaVersion: 1,
    ruleset: "D&D 5e 2014",
    xp,
    xpLevel,
    totalLevel,
    levelDelta: totalLevel - toInteger(character.level, totalLevel),
    classOrder: order,
    classLevels: levels,
    classHistory,
    primaryClass: primary,
    proficiencyBonus: pb,
    savingThrowProficiencies,
    abilityScores: ability.scores,
    classFeatureBonuses: ability.classBonuses,
    hitDie: getClassDefinition(catalog, primary).hitDie,
    hitDice,
    combatRules: {
      extraAttackCount,
      extraAttackSources
    },
    maxHp,
    hitPointCalculation,
    hp: currentHp,
    features: allFeatures,
    featureCount: featureIds.size,
    classes,
    resources,
    spellcasting,
    pendingChoices,
    multiclassProficiencies: multiclassProficiencyValidation.proficiencies,
    errors,
    valid: errors.length === 0,
    readyToCommit: errors.length === 0 && pendingChoices.length === 0
  };
}

function readHitDiceSpent(progression, character) {
  const raw = character.hitDiceSpent ?? character.inventoryState?.hitDiceSpent ?? {};
  const pool = progression.hitDice ?? {};
  if (Number.isInteger(raw)) {
    const entries = Object.entries(pool);
    if (entries.length !== 1 || raw < 0 || raw > entries[0][1]) {
      throw new RangeError("Sayısal Can Zarı harcaması yalnızca tek sınıflı karakterde ve havuz sınırları içinde kullanılabilir.");
    }
    return { [entries[0][0]]: raw };
  }
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) {
    throw new RangeError("Can Zarları harcama kaydı geçersiz.");
  }
  const spent = {};
  for (const [die, rawCount] of Object.entries(raw)) {
    const count = toInteger(rawCount, -1);
    if (!Object.prototype.hasOwnProperty.call(pool, die) || count < 0 || count > pool[die]) {
      throw new RangeError("Can Zarı harcama kaydı havuzla uyuşmuyor: " + die);
    }
    spent[die] = count;
  }
  return spent;
}

export function applyRestToProgression(progression, character, restType, hitDiceToRecover = {}) {
  if (!["short", "long"].includes(restType)) throw new RangeError("Dinlenme türü short veya long olmalı.");
  const spent = readHitDiceSpent(progression, character);
  const totalHitDice = Object.values(progression.hitDice ?? {}).reduce((sum, count) => sum + count, 0);
  const result = structuredClone(progression);
  if (restType === "long") {
    const currentHp = toInteger(progression.hp, progression.maxHp);
    if (currentHp < 1) throw new RangeError("0 Can Puanıyla uzun dinlenmenin faydalarından yararlanılamaz.");
    result.hp = progression.maxHp;
  }
  for (const [resourceId, resource] of Object.entries(result.resources ?? {})) {
    if (restType === "long" || resource.recharge === "short_rest" || resource.recharge === "short_or_long_rest") {
      resource.current = resource.max;
    }
  }
  if (restType === "long") {
    const recoveryBudget = Math.max(1, Math.floor(totalHitDice / 2));
    const selected = Object.entries(hitDiceToRecover ?? {});
    const selectedTotal = selected.reduce((sum, [, amount]) => sum + toInteger(amount, -1), 0);
    if (selectedTotal < 0 || selectedTotal > recoveryBudget) {
      throw new RangeError("Uzun dinlenmede en fazla " + recoveryBudget + " Hit Die yenilenebilir.");
    }
    const spentNext = { ...spent };
    for (const [die, amount] of selected) {
      const recover = toInteger(amount, -1);
      if (!Object.prototype.hasOwnProperty.call(progression.hitDice ?? {}, die) ||
          recover < 0 || recover > toInteger(spentNext[die], 0)) {
        throw new RangeError("Harcanmamış veya bulunmayan Hit Die yenilenemez: " + die);
      }
      spentNext[die] = toInteger(spentNext[die], 0) - recover;
    }
    result.hitDiceSpent = spentNext;
    result.hitDiceRecoveryBudget = recoveryBudget;
  } else {
    if (Object.keys(hitDiceToRecover ?? {}).length) throw new RangeError("Hit Die yalnızca uzun dinlenmede yenilenir.");
    result.hitDiceSpent = spent;
  }
  result.restApplied = restType;
  return result;
}

export function applyHitDieSpend(progression, character, die, roll) {
  const dieKey = String(die).toLowerCase();
  const faces = toInteger(dieKey.replace(/^d/, ""), 0);
  if (![6, 8, 10, 12].includes(faces) || !progression.hitDice?.[dieKey]) {
    throw new RangeError("Bu karakterde böyle bir Hit Die yok: " + die);
  }
  const rolled = toInteger(roll, -1);
  if (rolled < 1 || rolled > faces) throw new RangeError("Hit Die sonucu 1 ile " + faces + " arasında olmalı.");
  const spent = readHitDiceSpent(progression, character);
  const alreadySpent = toInteger(spent[dieKey], 0);
  if (alreadySpent >= progression.hitDice[dieKey]) throw new RangeError("Bu türden harcanmamış Hit Die kalmadı.");
  const conModifier = Number.isInteger(progression.hitPointCalculation?.constitutionModifier)
    ? progression.hitPointCalculation.constitutionModifier
    : abilityModifier(progression.abilityScores.constitution);
  const featChoices = [
    ...(Array.isArray(character?.featChoices) ? character.featChoices : []),
    ...(Array.isArray(character?.asiChoices)
      ? character.asiChoices.filter(choice => choice?.type === "feat")
      : [])
  ];
  const hasDurable = featChoices.some(choice => {
    const identifiers = [choice?.featId, choice?.id, choice?.legacyId, choice?.featName, choice?.name];
    return identifiers.some(identifier => {
      const normalized = normalizeText(identifier);
      return normalized === "durable" || normalized === "saglam" ||
        normalized === "feat phb 2014 durable" || slug(normalized) === "feat_phb_2014_durable";
    });
  });
  // Without Durable, negative CON can reduce a Hit Die's healing to zero.
  // Durable sets the minimum to twice CON modifier, with an absolute floor of 2.
  const restored = hasDurable
    ? Math.max(2, 2 * conModifier, rolled + conModifier)
    : Math.max(0, rolled + conModifier);
  const currentHp = Math.max(0, Math.min(progression.maxHp, toInteger(progression.hp, progression.maxHp)));
  const result = structuredClone(progression);
  result.hitDiceSpent = { ...spent, [dieKey]: alreadySpent + 1 };
  result.hp = Math.min(progression.maxHp, currentHp + restored);
  result.hitDieHealing = { die: dieKey, roll: rolled, constitutionModifier: conModifier, restored: result.hp - currentHp };
  return result;
}

export function applyResourceSpend(progression, resourceId, amount = 1) {
  const spend = toInteger(amount, -1);
  if (spend <= 0) throw new RangeError("Harcanacak kaynak miktarı pozitif tam sayı olmalı.");
  const resource = progression.resources?.[resourceId];
  if (!resource) throw new RangeError("Kaynak bulunamadı: " + resourceId);
  if (resource.unlimited || resource.max === null) return structuredClone(progression);
  if (resource.current < spend) throw new RangeError("Yeterli kaynak yok: " + resourceId);
  const result = structuredClone(progression);
  result.resources[resourceId].current -= spend;
  return result;
}

export function validateCharacterProgression(catalog, inputCharacter) {
  const projection = deriveCharacterProgression(catalog, inputCharacter);
  return {
    valid: projection.valid,
    readyToCommit: projection.readyToCommit,
    errors: projection.errors,
    pendingChoices: projection.pendingChoices,
    projection
  };
}
