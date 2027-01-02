import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  CLASS_KEYS,
  applyResourceSpend,
  applyRestToProgression,
  applyHitDieSpend,
  deriveCharacterProgression,
  proficiencyBonus,
  validateCharacterProgression,
  xpLevelForXp
} from "../engine/progression-engine.v1.mjs";

const catalog = JSON.parse(readFileSync(new URL("../catalog/classes.v1.json", import.meta.url), "utf8"));
const ABILITIES = ["str", "dex", "con", "int", "wis", "cha"];

function baseCharacter(classKey, level = 1, extra = {}) {
  const def = catalog.classes[classKey];
  const subclass = def.subclasses?.[0] ?? null;
  const asiChoices = (def.asiLevels ?? [])
    .filter(value => value <= level)
    .map(value => ({ classLevel: value, level: value, type: "feat", featName: "Test Hüneri" }));
  const classChoices = {};
  if (classKey === "warlock") {
    const invocationCount = Number(def.classTableGroups[0].rows[level - 1][4]) || 0;
    classChoices.warlock = {
      pactBoon: level >= 3 ? "blade" : null,
      invocations: Array.from({ length: invocationCount }, (_, index) => "test_invocation_" + (index + 1))
    };
  }
  if (classKey === "sorcerer") {
    const metamagicCount = level >= 17 ? 4 : level >= 10 ? 3 : level >= 3 ? 2 : 0;
    classChoices.sorcerer = {
      metamagic: Array.from({ length: metamagicCount }, (_, index) => "test_metamagic_" + (index + 1))
    };
  }
  return {
    name: "Sentetik Karakter",
    class: classKey,
    level,
    xp: catalog.progression.xpThresholds[level - 1],
    baseAbilityScores: { str: 10, dex: 10, con: 10, int: 10, wis: 10, cha: 10 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices,
    subclass: subclass?.name ?? null,
    classChoices,
    ...extra
  };
}

test("Kanguen katalog sürümü ve 12 PHB sınıfı eksiksiz", () => {
  assert.equal(catalog.source.version, "1.44.0");
  assert.equal(CLASS_KEYS.length, 12);
  assert.deepEqual(new Set(CLASS_KEYS), new Set(Object.keys(catalog.classes)));
  for (const key of CLASS_KEYS) {
    const def = catalog.classes[key];
    assert.ok([6, 8, 10, 12].includes(def.hitDie), key + " Hit Die geçerli olmalı");
    assert.equal(def.classFeatures.length, 20, key + " sınıfı 1–20 tablo satırına sahip olmalı");
    assert.ok(def.classFeatures.every((entry, index) => entry.classLevel === index + 1), key + " seviye kayıtları sıralı olmalı");
    assert.ok(def.subclassFeatureLevels.length > 0, key + " alt sınıf açılma seviyeleri olmalı");
    assert.ok(def.subclasses.length > 0, key + " alt sınıf kataloğu boş olmamalı");
    for (const subclass of def.subclasses) {
      assert.equal(subclass.subclassFeatures.length, def.subclassFeatureLevels.length,
        key + " / " + subclass.name + " alt sınıf tabloları seviye işaretleriyle hizalı olmalı");
    }
  }
});

test("XP eşikleri ve uzmanlık bonusu 2014 seviye tablosuyla birebir", () => {
  const expected = [0, 300, 900, 2700, 6500, 14000, 23000, 34000, 48000, 64000,
    85000, 100000, 120000, 140000, 165000, 195000, 225000, 265000, 305000, 355000];
  assert.deepEqual(catalog.progression.xpThresholds, expected);
  assert.deepEqual(expected.map((_, index) => proficiencyBonus(catalog, index + 1)),
    [2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 6, 6, 6, 6]);
  for (let level = 1; level <= 20; level++) {
    assert.equal(xpLevelForXp(catalog, expected[level - 1]), level);
    if (level > 1) assert.equal(xpLevelForXp(catalog, expected[level - 1] - 1), level - 1);
  }
});

test("12 sınıfın 1–20 ilerlemesi, HP, Hit Dice, özellik ve seçim projeksiyonu", () => {
  for (const key of CLASS_KEYS) {
    const def = catalog.classes[key];
    for (let level = 1; level <= 20; level++) {
      const character = baseCharacter(key, level);
      if (key === "rogue") {
        character.classSkillProficiencies = ["acrobatics", "athletics", "insight", "stealth"];
        character.subclass = "Hırsız";
        character.classChoices.rogue = {
          expertise: level >= 6
            ? ["acrobatics", "athletics", "insight", "stealth"]
            : ["acrobatics", "athletics"]
        };
      }
      const progression = deriveCharacterProgression(catalog, character);
      assert.equal(progression.totalLevel, level, key + " " + level);
      assert.equal(progression.proficiencyBonus, proficiencyBonus(catalog, level), key + " " + level);
      assert.equal(progression.hitDie, def.hitDie, key + " " + level);
      const conScore = key === "barbarian" && level === 20 ? 14 : 10;
      const expectedHp = def.hitDie + (level - 1) * (Math.floor(def.hitDie / 2) + 1) +
        level * Math.floor((conScore - 10) / 2);
      assert.equal(progression.maxHp, expectedHp, key + " " + level);
      assert.equal(Object.values(progression.hitDice).reduce((a, b) => a + b, 0), level);
      assert.ok(progression.features.some(feature => feature.source === "class" && typeof feature.name === "string"),
        key + " " + level + " en az bir sınıf özelliği taşımalı");
      assert.equal(progression.errors.length, 0, key + " " + level + " " + progression.errors.join("; "));
      assert.equal(progression.pendingChoices.length, 0, key + " " + level + " " + JSON.stringify(progression.pendingChoices));
      assert.equal(progression.readyToCommit, true, key + " " + level);
    }
  }
});

test("12 sınıfın Hit Die havuzu ve ilk seviye HP hesabı doğru", () => {
  for (const key of CLASS_KEYS) {
    const def = catalog.classes[key];
    const progression = deriveCharacterProgression(catalog, baseCharacter(key, 1));
    assert.deepEqual(progression.hitDice, { ["d" + def.hitDie]: 1 });
    assert.equal(progression.maxHp, def.hitDie);
  }
});

test("sınıfa özel kaynak tabloları ve sınıf mekanikleri hesaplanır", () => {
  const barbarian = deriveCharacterProgression(catalog, baseCharacter("barbarian", 20));
  assert.equal(barbarian.resources["barbarian.rage"].unlimited, true);
  assert.equal(barbarian.resources["barbarian.rage"].damageBonus, 4);
  assert.equal(barbarian.abilityScores.strength, 14);
  assert.equal(barbarian.abilityScores.constitution, 14);

  const bard5 = deriveCharacterProgression(catalog, baseCharacter("bard", 5, {
    baseAbilityScores: { str: 10, dex: 10, con: 10, int: 10, wis: 10, cha: 14 }
  }));
  assert.equal(bard5.resources["bard.bardic_inspiration"].max, 2);
  assert.equal(bard5.resources["bard.bardic_inspiration"].recharge, "short_or_long_rest");
  assert.equal(bard5.resources["bard.bardic_inspiration"].die, "d8");
  assert.deepEqual(bard5.spellcasting.byClass.bard.slots.slice(0, 3), [4, 3, 2]);

  const cleric18 = deriveCharacterProgression(catalog, baseCharacter("cleric", 18));
  assert.equal(cleric18.resources["shared.channel_divinity"].max, 3);

  const druid8 = deriveCharacterProgression(catalog, baseCharacter("druid", 8));
  assert.equal(druid8.resources["druid.wild_shape"].max, 2);
  assert.equal(druid8.resources["druid.wild_shape"].maxChallengeRating, 1);
  assert.equal(druid8.resources["druid.wild_shape"].canFly, true);

  const fighter17 = deriveCharacterProgression(catalog, baseCharacter("fighter", 17, {
    subclass: "Savaş Üstadı"
  }));
  assert.equal(fighter17.resources["fighter.action_surge"].max, 2);
  assert.equal(fighter17.resources["fighter.indomitable"].max, 3);
  assert.equal(fighter17.resources["fighter.superiority_dice"].max, 6);
  assert.equal(fighter17.resources["fighter.superiority_dice"].die, "d10");

  const monk5 = deriveCharacterProgression(catalog, baseCharacter("monk", 5, {
    baseAbilityScores: { str: 10, dex: 10, con: 10, int: 10, wis: 14, cha: 10 }
  }));
  assert.equal(monk5.resources["monk.ki"].max, 5);
  assert.equal(monk5.resources["monk.ki"].saveDc, 13);
  assert.deepEqual(monk5.classes.monk.derived.martialArts.damageDie, { count: 1, die: 6 });

  const paladin3 = deriveCharacterProgression(catalog, baseCharacter("paladin", 3));
  assert.equal(paladin3.resources["paladin.lay_on_hands"].max, 15);
  assert.equal(paladin3.resources["shared.channel_divinity"].max, 1);

  const rogue20 = deriveCharacterProgression(catalog, baseCharacter("rogue", 20));
  assert.deepEqual(rogue20.classes.rogue.derived.sneakAttack.dice, { count: 10, die: 6 });

  const sorcerer5 = deriveCharacterProgression(catalog, baseCharacter("sorcerer", 5));
  assert.equal(sorcerer5.resources["sorcerer.sorcery_points"].max, 5);

  const warlock5 = deriveCharacterProgression(catalog, baseCharacter("warlock", 5));
  assert.equal(warlock5.resources["warlock.pact_slots"].max, 2);
  assert.equal(warlock5.resources["warlock.pact_slots"].slotLevel, 3);
  assert.equal(warlock5.classes.warlock.derived.eldritchInvocationsKnown, 3);
  assert.equal(warlock5.resources["warlock.eldritch_invocations"], undefined);

  const wizard20 = deriveCharacterProgression(catalog, baseCharacter("wizard", 20));
  assert.equal(wizard20.resources["wizard.arcane_recovery"].spellLevelsRecoverable, 10);

  const sorcerer3 = validateCharacterProgression(catalog, {
    ...baseCharacter("sorcerer", 3),
    classChoices: { sorcerer: { metamagic: ["careful_spell"] } }
  });
  assert.ok(sorcerer3.pendingChoices.some(choice => choice.type === "metamagic" && choice.expected === 2));
});

test("2014 seviye artışı maksimum HP ve Can Zarı havuzunu artırır, mevcut HP'yi iyileştirmez", () => {
  const levelOne = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 1),
    hp: 3,
    maxHp: 10
  });
  const levelTwo = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 2),
    hp: 3,
    maxHp: 10
  });

  assert.equal(levelOne.maxHp, 10);
  assert.equal(levelTwo.maxHp, 16, "Savaşçı 2: ilk d10 10 + sonraki sabit 6");
  assert.equal(levelTwo.hp, 3, "seviye artışı mevcut HP'yi kendiliğinden iyileştirmemeli");
  assert.deepEqual(levelTwo.hitDice, { d10: 2 }, "seviye atlayınca bir Can Zarı kazanılmalı");
});

test("Dayanıklılık değiştiricisi artışı her seviye için yalnızca maksimum HP'yi artırır", () => {
  const progression = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    baseAbilityScores: { str: 10, dex: 10, con: 16, int: 10, wis: 10, cha: 10 },
    maxHp: 44,
    hp: 20
  });

  assert.equal(progression.maxHp, 49, "CON +2'den +3'e çıkınca 5. seviyede maksimum HP 5 artmalı");
  assert.equal(progression.hp, 20, "CON değişikliği mevcut HP'yi iyileştirmemeli");
});

test("Hit Die harcaması CON değiştiricisiyle HP iyileştirir ve bir zar tüketir", () => {
  const progression = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    baseAbilityScores: { str: 10, dex: 10, con: 14, int: 10, wis: 10, cha: 10 },
    hp: 10
  });
  assert.equal(progression.maxHp, 44, "Savaşçı 5 / CON 14 sabit ortalamayla 44 maksimum cana sahip olmalı");
  assert.equal(progression.hp, 10, "Geçerli maksimum canla yeniden hesaplama mevcut HP'yi değiştirmemeli");

  const healed = applyHitDieSpend(progression, { hitDiceSpent: { d10: 0 } }, "d10", 6);
  assert.equal(healed.hp, 18);
  assert.equal(healed.hitDiceSpent.d10, 1);
  assert.deepEqual(healed.hitDieHealing, { die: "d10", roll: 6, constitutionModifier: 2, restored: 8 });
  assert.throws(() => applyHitDieSpend(progression, { hitDiceSpent: { d10: 5 } }, "d10", 6), /harcanmamış Hit Die/);
  assert.throws(() => applyHitDieSpend(progression, { hitDiceSpent: {} }, "d10", 11), /1 ile 10/);
});

test("Negatif Dayanıklılık değiştiricisi Can Zarı iyileştirmesini 0 HP ile sınırlar", () => {
  const progression = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    baseAbilityScores: { str: 10, dex: 10, con: 3, int: 10, wis: 10, cha: 10 },
    hp: 1
  });
  assert.equal(progression.hitPointCalculation.constitutionModifier, -4);

  const result = applyHitDieSpend(progression, { hitDiceSpent: { d10: 0 } }, "d10", 1);
  assert.equal(result.hp, 1, "1 + CON -4 sonucu 0 HP iyileştirme vermeli");
  assert.equal(result.hitDiceSpent.d10, 1, "0 HP iyileştirse de zar harcanır");
  assert.equal(result.hitDieHealing.restored, 0);
});

test("Sağlam hüneri Can Zarı iyileştirmesini en az 2 veya CON değiştiricisinin iki katına çıkarır", () => {
  const progression = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    baseAbilityScores: { str: 10, dex: 10, con: 16, int: 10, wis: 10, cha: 10 },
    hp: 1
  });

  const result = applyHitDieSpend(progression, {
    hitDiceSpent: { d10: 0 },
    asiChoices: [{ type: "feat", featId: "feat_phb_2014_durable", featName: "Sağlam" }]
  }, "d10", 1);

  assert.equal(progression.hitPointCalculation.constitutionModifier, 3);
  assert.equal(result.hitDieHealing.restored, 6, "1 + CON 3 sonucu 4 olsa da Sağlam alt sınırı 6 olmalı");
  assert.equal(result.hp, 7);
  assert.equal(result.hitDiceSpent.d10, 1);
});

test("Çetin hüneri karakter seviyesinin iki katı kadar maksimum can ekler", () => {
  const progression = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    baseAbilityScores: { str: 10, dex: 10, con: 14, int: 10, wis: 10, cha: 10 },
    featChoices: [{ featId: "feat_phb_2014_tough", featName: "Çetin", level: 4 }]
  });

  assert.equal(progression.maxHp, 54, "Savaşçı 5 / CON 14: 44 temel + 10 Çetin");
  assert.equal(progression.hitPointCalculation.toughBonus, 10);
});

test("envanterden gelen etkin CON ve seviye başına can bonusu HP ile Hit Die hesabına yansır", () => {
  const progression = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    baseAbilityScores: { str: 10, dex: 10, con: 14, int: 10, wis: 10, cha: 10 },
    featChoices: [{ featId: "feat_phb_2014_tough", featName: "Çetin", level: 4 }],
    maxHp: 44,
    hp: 20
  }, {
    effectiveAbilityScores: { con: 16 },
    inventoryActiveBonuses: { maxHpPerLevelBonus: 1 }
  });

  assert.equal(progression.abilityScores.constitution, 14, "kalıcı temel yetenek kaydı değiştirilmemeli");
  assert.equal(progression.hitPointCalculation.constitutionScore, 16);
  assert.equal(progression.hitPointCalculation.constitutionModifier, 3);
  assert.equal(progression.hitPointCalculation.inventoryBonus, 5);
  assert.equal(progression.hitPointCalculation.toughBonus, 10);
  assert.equal(progression.maxHp, 64, "49 etkin CON HP + 10 Çetin + 5 envanter");
  assert.equal(progression.hp, 20, "CON ve envanter kaynaklı maksimum HP artışları mevcut HP'yi iyileştirmemeli");

  const healed = applyHitDieSpend(progression, { hitDiceSpent: { d10: 0 } }, "d10", 6);
  assert.equal(healed.hp, 29, "Hit Die iyileştirmesi mevcut 20 HP'ye etkin CON +3 eklemeli");
  assert.deepEqual(healed.hitDieHealing, { die: "d10", roll: 6, constitutionModifier: 3, restored: 9 });
});

test("zarla belirlenen seviye HP artışları maxHP hesabında korunur", () => {
  const hpGains = [2, 3, 4, 5].map(classLevel => ({
    classKey: "fighter",
    classLevel,
    mode: "roll",
    roll: 3
  }));
  const progression = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    baseAbilityScores: { str: 10, dex: 10, con: 14, int: 10, wis: 10, cha: 10 },
    hpGains,
    hp: 10,
    maxHp: 32
  });

  assert.equal(progression.maxHp, 32, "İlk seviye d10+CON 12; sonraki dört zar 3+CON 2 toplam 20");
  assert.equal(progression.hp, 10, "HP kaybı, aynı zar-temelli maksimum canla korunmalı");

  const healed = applyHitDieSpend(progression, { hitDiceSpent: { d10: 0 } }, "d10", 6);
  assert.equal(healed.hp, 18);
  assert.equal(healed.hitDieHealing.restored, 8);
});

test("maksimum HP yükselince mevcut HP aynı kalır ve Hit Die bu değere eklenir", () => {
  const progression = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    baseAbilityScores: { str: 10, dex: 10, con: 14, int: 10, wis: 10, cha: 10 },
    hp: 10,
    maxHp: 32
  });

  assert.equal(progression.maxHp, 44);
  assert.equal(progression.hp, 10, "Maksimum HP 32'den 44'e yükselse de mevcut HP değişmemeli");

  const healed = applyHitDieSpend(progression, { hitDiceSpent: { d10: 0 } }, "d10", 6);
  assert.equal(healed.hp, 18, "6 + CON 2 iyileştirmesi mevcut 10 HP'ye eklenmeli");
  assert.equal(healed.hitDieHealing.restored, 8);
});

test("çoklu sınıfta Kutsal Yönlendirme kullanımları birikmez", () => {
  const character = {
    class: "Cleric",
    classHistory: ["cleric","cleric","cleric","cleric","cleric","cleric","paladin","paladin","paladin"],
    classLevels: { cleric: 6, paladin: 3 },
    classOrder: ["cleric", "paladin"],
    subclasses: { cleric: "Yaşam Alanı", paladin: "Bağlılık Yemini" },
    baseAbilityScores: { str: 15, dex: 10, con: 12, int: 10, wis: 16, cha: 14 },
    xp: 48000,
    level: 9
  };
  const progression = deriveCharacterProgression(catalog, character);
  assert.equal(progression.resources["shared.channel_divinity"].max, 2);
  assert.deepEqual(progression.resources["shared.channel_divinity"].availableSources, ["cleric", "paladin"]);
  assert.equal(progression.resources["cleric.channel_divinity"], undefined);
  assert.equal(progression.resources["paladin.oath_channel_divinity"], undefined);
});

test("Barbar ve Keşiş Zırhsız Savunma formülleri ayrı ve yığılmaz seçeneklerdir", () => {
  const barbarian = deriveCharacterProgression(catalog, baseCharacter("barbarian", 1));
  const monk = deriveCharacterProgression(catalog, baseCharacter("monk", 1));
  assert.deepEqual(barbarian.classes.barbarian.derived.unarmoredDefense.abilityFormula, ["dexterity", "constitution"]);
  assert.equal(barbarian.classes.barbarian.derived.unarmoredDefense.shieldAllowed, true);
  assert.deepEqual(monk.classes.monk.derived.unarmoredDefense.abilityFormula, ["dexterity", "wisdom"]);
  assert.equal(monk.classes.monk.derived.unarmoredDefense.shieldAllowed, false);
});

test("kaynak harcama ve kısa/uzun dinlenme yenilemeleri ayrıştırılır", () => {
  const character = baseCharacter("monk", 5);
  const progression = deriveCharacterProgression(catalog, character);
  const spent = applyResourceSpend(progression, "monk.ki", 2);
  assert.equal(spent.resources["monk.ki"].current, 3);
  assert.throws(() => applyResourceSpend(spent, "monk.ki", 4), /Yeterli kaynak yok/);
  assert.equal(progression.resources["monk.ki"].current, 5, "saf işlem önceki projeksiyonu değiştirmemeli");

  const wizard = deriveCharacterProgression(catalog, baseCharacter("wizard", 5));
  const arcaneSpent = applyResourceSpend(wizard, "wizard.arcane_recovery", 1);
  const shortRest = applyRestToProgression(arcaneSpent, {}, "short");
  assert.equal(shortRest.resources["wizard.arcane_recovery"].current, 0);
  const longRest = applyRestToProgression(shortRest, {}, "long");
  assert.equal(longRest.resources["wizard.arcane_recovery"].current, 1);
  assert.equal(longRest.hp, longRest.maxHp, "uzun dinlenme tüm HP'yi geri kazandırmalı");
});

test("0 HP ile başlayan karakter uzun dinlenme faydası alamaz", () => {
  const dying = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    hp: 0
  });
  assert.throws(
    () => applyRestToProgression(dying, { hitDiceSpent: { d10: 0 } }, "long"),
    /0 Can Puanıyla uzun dinlenmenin faydalarından/
  );
});

test("uzun dinlenmede Hit Die yenilemesi oyuncunun seçimine bağlı ve yarı havuzla sınırlı", () => {
  const progression = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 5),
    baseAbilityScores: { str: 15, dex: 10, con: 10, int: 10, wis: 10, cha: 15 },
    classHistory: ["fighter","fighter","bard","bard","bard"],
    classLevels: { fighter: 2, bard: 3 },
    classOrder: ["fighter", "bard"],
    subclasses: { fighter: "Şampiyon", bard: "Bilgi Koleji" },
    asiChoices: [],
    xp: 6500,
    level: 5
  });
  const character = { hitDiceSpent: { d10: 2, d8: 1 } };
  const rest = applyRestToProgression(progression, character, "long", { d10: 1, d8: 1 });
  assert.equal(rest.hitDiceRecoveryBudget, 2);
  assert.deepEqual(rest.hitDiceSpent, { d10: 1, d8: 0 });
  assert.throws(() => applyRestToProgression(progression, character, "long", { d10: 2, d8: 1 }), /en fazla 2/);
  assert.throws(() => applyRestToProgression(progression, character, "short", { d8: 1 }), /yalnızca uzun dinlenmede/);
});

test("çoklu sınıfta toplam seviye, önkoşul, Hit Dice ve büyü yuvası hesabı", () => {
  const character = {
    class: "Wizard",
    classHistory: ["wizard","wizard","wizard","paladin","paladin","paladin","paladin","ranger","ranger","ranger","warlock","warlock"],
    classLevels: { wizard: 3, paladin: 4, ranger: 3, warlock: 2 },
    classOrder: ["wizard", "paladin", "ranger", "warlock"],
    subclasses: {
      wizard: "Abjuration Okulu",
      paladin: "Kadimlerin Yemini",
      ranger: "Avcı",
      warlock: "Baş Fey"
    },
    baseAbilityScores: { str: 15, dex: 15, con: 15, int: 15, wis: 15, cha: 15 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [{ classKey: "paladin", classLevel: 4, type: "feat", featName: "Test Hüneri" }],
    classChoices: { warlock: { invocations: ["devils_sight", "beast_speech"] } },
    hp: 20,
    maxHp: 20,
    level: 12,
    xp: 100000
  };
  const result = validateCharacterProgression(catalog, character);
  assert.equal(result.valid, true, result.errors.join("; "));
  assert.equal(result.projection.totalLevel, 12);
  assert.equal(result.projection.proficiencyBonus, 4);
  assert.equal(result.projection.spellcasting.effectiveCasterLevel, 6);
  assert.deepEqual(result.projection.spellcasting.multiclassSlots, catalog.progression.multiclassSpellSlots[5].slots);
  assert.equal(result.projection.spellcasting.pactMagic.count, 2);
  assert.deepEqual(result.projection.hitDice, { d6: 3, d8: 2, d10: 7 });
  assert.equal(result.projection.classes.paladin.savingThrows.length, 0, "ikinci sınıf yeni kurtulma yeterliliği vermez");
  assert.equal(result.projection.classes.wizard.savingThrows.length, 2, "ilk sınıf kurtulma yeterliliklerini korur");
});

test("çoklu sınıf önkoşulu, sınıfa giriş anındaki özellik puanlarına göre hesaplanır", () => {
  const common = {
    class: "fighter",
    classLevels: { fighter: 4, wizard: 1 },
    classOrder: ["fighter", "wizard"],
    subclasses: { fighter: "Şampiyon" },
    baseAbilityScores: { str: 13, dex: 10, con: 10, int: 12, wis: 10, cha: 10 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [{ classKey: "fighter", classLevel: 4, level: 4,
      type: "ability", mode: "plus2", abilityA: "int" }],
    level: 5,
    xp: 6500
  };
  const eligible = deriveCharacterProgression(catalog, {
    ...common,
    classHistory: ["fighter","fighter","fighter","fighter","wizard"]
  });
  assert.equal(eligible.errors.length, 0, eligible.errors.join("; "));
  assert.equal(eligible.abilityScores.intelligence, 14);

  const enteredTooEarly = deriveCharacterProgression(catalog, {
    ...common,
    classHistory: ["fighter","wizard","fighter","fighter","fighter"]
  });
  assert.ok(enteredTooEarly.abilityScores.intelligence === 14,
    "sonraki ASI nihai Zekâyı 14'e çıkarmalı");
  assert.ok(enteredTooEarly.errors.some(error => error.includes("wizard") && error.includes("giriş anında")),
    enteredTooEarly.errors.join("; "));
});

test("çoklu sınıf bekleyen seçimleri toplam karakter seviyesine bağlar", () => {
  const projection = deriveCharacterProgression(catalog, {
    class: "fighter",
    classLevels: { fighter: 2, bard: 3 },
    classOrder: ["fighter", "bard"],
    classHistory: ["fighter","fighter","bard","bard","bard"],
    baseAbilityScores: { str: 15, dex: 10, con: 10, int: 10, wis: 10, cha: 15 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [],
    level: 5,
    xp: 6500
  });
  const subclass = projection.pendingChoices.find(choice =>
    choice.type === "subclass" && choice.classKey === "bard"
  );
  assert.equal(subclass.classLevel, 3);
  assert.equal(subclass.characterLevel, 5,
    "Bard 3. sınıf seviyesi toplam karakter seviyesinin 5. adımında alınmış olmalı");
  const proficiency = projection.pendingChoices.find(choice =>
    choice.type === "multiclass_proficiencies" && choice.classKey === "bard"
  );
  assert.equal(proficiency.characterLevel, 3,
    "Bard giriş uzmanlığı yeni sınıfa geçilen 3. toplam seviye adımına bağlanmalı");
});

test("çoklu sınıfta ilk alınan sınıfın da önkoşulu uygulanır", () => {
  const result = validateCharacterProgression(catalog, {
    class: "Wizard",
    classHistory: ["wizard","wizard","wizard","fighter"],
    classLevels: { wizard: 3, fighter: 1 },
    classOrder: ["wizard", "fighter"],
    subclasses: { wizard: "Abjuration Okulu" },
    baseAbilityScores: { str: 15, dex: 10, con: 10, int: 12, wis: 10, cha: 10 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [],
    level: 4,
    xp: 2700
  });
  assert.equal(result.valid, false, "çoklu sınıfta ilk sınıfın da 13 puan önkoşulu aranmalı");
  assert.ok(result.errors.some(error => error.includes("wizard")), result.errors.join("; "));
});

test("Sehhar'ın Susuz Kılıç çağrısı Ekstra Saldırı ile birikmez", () => {
  const projection = deriveCharacterProgression(catalog, {
    class: "fighter",
    classHistory: ["fighter","fighter","fighter","fighter","fighter","warlock","warlock","warlock","warlock","warlock"],
    classLevels: { fighter: 5, warlock: 5 },
    classOrder: ["fighter", "warlock"],
    subclasses: { fighter: "Şampiyon", warlock: "Zebani" },
    classChoices: {
      warlock: {
        pactBoon: "blade",
        eldritchBlastKnown: true,
        invocations: ["thirsting_blade", "devils_sight", "armor_of_shadows"]
      }
    },
    baseAbilityScores: { str: 15, dex: 15, con: 15, int: 10, wis: 10, cha: 15 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [
      { classKey: "fighter", classLevel: 4, level: 4, type: "feat", featName: "Test Hüneri" },
      { classKey: "warlock", classLevel: 4, level: 4, type: "feat", featName: "Test Hüneri" }
    ],
    level: 10,
    xp: 64000
  });
  assert.equal(projection.errors.length, 0, projection.errors.join("; "));
  assert.equal(projection.combatRules.extraAttackCount, 2);
  assert.equal(projection.combatRules.extraAttackSources.some(source =>
    source.featureId === "warlock:invocation:thirsting_blade"
  ), true);
});

test("Fighter 2014 Extra Attack projection follows the 5th, 11th and 20th class-level tiers", () => {
  for (const [level, expected] of [[5, 2], [11, 3], [20, 4]]) {
    const projection = deriveCharacterProgression(catalog, baseCharacter("fighter", level));
    assert.equal(projection.combatRules.extraAttackCount, expected, "Fighter " + level);
    assert.equal(projection.valid, true, projection.errors.join("; "));
  }
});

test("Thirsting Blade does not grant Extra Attack without Pact of the Blade", () => {
  const character = baseCharacter("warlock", 5);
  character.classChoices.warlock.pactBoon = "tome";
  character.classChoices.warlock.invocations[0] = "thirsting_blade";
  const projection = deriveCharacterProgression(catalog, character);
  assert.equal(projection.combatRules.extraAttackCount, 1);
  assert.match(projection.errors.join(" "), /Kılıç Ahdi/);
});

test("Cesaret Koleji'nin iç içe kayıtlı Ekstra Saldırısı çoklu sınıfta yığılmaz", () => {
  const projection = deriveCharacterProgression(catalog, {
    class: "fighter",
    classLevels: { fighter: 5, bard: 6 },
    classOrder: ["fighter", "bard"],
    classHistory: ["fighter","fighter","fighter","fighter","fighter","bard","bard","bard","bard","bard","bard"],
    subclasses: { fighter: "Şampiyon", bard: "Cesaret Koleji" },
    baseAbilityScores: { str: 15, dex: 10, con: 14, int: 10, wis: 10, cha: 15 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [
      { classKey: "fighter", classLevel: 4, level: 4, type: "feat", featName: "Test Hüneri" },
      { classKey: "bard", classLevel: 4, level: 9, type: "feat", featName: "Test Hüneri" }
    ],
    level: 11,
    xp: 85000
  });
  assert.equal(projection.errors.length, 0, projection.errors.join("; "));
  assert.equal(projection.combatRules.extraAttackCount, 2);
  assert.ok(projection.combatRules.extraAttackSources.some(source =>
    source.classKey === "bard" && source.classLevel === 6 && source.attacks === 2
  ));
  assert.ok(projection.combatRules.extraAttackSources.some(source =>
    source.classKey === "fighter" && source.classLevel === 5 && source.attacks === 2
  ));
});

test("2014 çoklu sınıf Ekstra Saldırı özellikleri birikmez; en yüksek sınıf özelliği uygulanır", () => {
  const asiChoices = [
    ...[4, 6, 8].map(classLevel => ({
      classKey: "fighter", classLevel, level: classLevel, type: "feat", featName: "Test Hüneri"
    })),
    { classKey: "paladin", classLevel: 4, level: 4, type: "feat", featName: "Test Hüneri" }
  ];
  const projection = deriveCharacterProgression(catalog, {
    class: "fighter",
    classHistory: [...Array(11).fill("fighter"), ...Array(5).fill("paladin")],
    classLevels: { fighter: 11, paladin: 5 },
    classOrder: ["fighter", "paladin"],
    subclasses: { fighter: "Şampiyon", paladin: "Bağlılık Yemini" },
    baseAbilityScores: { str: 15, dex: 15, con: 15, int: 10, wis: 10, cha: 15 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices,
    level: 16,
    xp: 195000
  });
  assert.equal(projection.errors.length, 0, projection.errors.join("; "));
  assert.equal(projection.combatRules.extraAttackCount, 3,
    "Fighter 11 grants three attacks; Paladin 5's Extra Attack must not add a fourth");
  assert.equal(projection.combatRules.extraAttackSources.some(source =>
    source.classKey === "fighter" && source.attacks === 3
  ), true);
  assert.equal(projection.combatRules.extraAttackSources.some(source =>
    source.classKey === "paladin" && source.attacks === 2
  ), true);
});

test("çoklu sınıfa giriş uzmanlıkları 2014 PHB tablosuna göre projekte edilir", () => {
  const roguePending = deriveCharacterProgression(catalog, {
    class: "fighter",
    classHistory: ["fighter","rogue"],
    classLevels: { fighter: 1, rogue: 1 },
    classOrder: ["fighter", "rogue"],
    baseAbilityScores: { str: 14, dex: 14, con: 10, int: 10, wis: 10, cha: 10 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [],
    level: 2,
    xp: 300
  });
  assert.deepEqual(roguePending.multiclassProficiencies.rogue.armor, ["light"]);
  assert.deepEqual(roguePending.multiclassProficiencies.rogue.tools, ["thieves_tools"]);
  assert.ok(roguePending.pendingChoices.some(choice =>
    choice.type === "multiclass_proficiencies" && choice.classKey === "rogue" &&
    choice.characterLevel === 2
  ));

  const bard = deriveCharacterProgression(catalog, {
    class: "fighter",
    classHistory: ["fighter","bard"],
    classLevels: { fighter: 1, bard: 1 },
    classOrder: ["fighter", "bard"],
    multiclassProficiencyChoices: { bard: { skill: "Atletizm", instrument: "lute" } },
    baseAbilityScores: { str: 14, dex: 10, con: 10, int: 10, wis: 10, cha: 14 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [],
    level: 2,
    xp: 300
  });
  assert.deepEqual(bard.multiclassProficiencies.bard.armor, ["light"]);
  assert.deepEqual(bard.multiclassProficiencies.bard.skills, ["Atletizm"]);
  assert.deepEqual(bard.multiclassProficiencies.bard.instruments, ["lute"]);
  assert.equal(bard.pendingChoices.some(choice => choice.type === "multiclass_proficiencies"), false);
});

test("temel özellik puanları yoksa tarihsel çoklu sınıf önkoşulu kapalı kalır", () => {
  const result = validateCharacterProgression(catalog, {
    class: "fighter",
    classLevels: { fighter: 1, rogue: 1 },
    classOrder: ["fighter", "rogue"],
    classHistory: ["fighter", "rogue"],
    abilityScores: { str: 13, dex: 15, con: 10, int: 10, wis: 10, cha: 10 },
    level: 2,
    xp: 300
  });
  assert.equal(result.valid, false);
  assert.ok(result.errors.some(error => error.includes("temel özellik puanları")), result.errors.join("; "));
});

test("çoklu sınıf classHistory zorunludur ve classLevels ile birebir eşleşmelidir", () => {
  const withoutHistory = validateCharacterProgression(catalog, {
    class: "fighter",
    classLevels: { fighter: 1, bard: 1 },
    classOrder: ["fighter", "bard"],
    baseAbilityScores: { str: 15, dex: 10, con: 10, int: 10, wis: 10, cha: 15 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    level: 2,
    xp: 300
  });
  assert.equal(withoutHistory.valid, false);
  assert.ok(withoutHistory.errors.some(error => error.includes("classHistory")), withoutHistory.errors.join("; "));
  assert.throws(
    () => deriveCharacterProgression(catalog, {
      class: "fighter",
      classLevels: { fighter: 2 },
      classOrder: ["fighter"],
      classHistory: ["fighter", "bard"],
      level: 2,
      xp: 300
    }),
    /classHistory ile classLevels/
  );
});

test("çoklu sınıf ilk sınıf sırası tam ve değiştirilemez olmalı", () => {
  const result = validateCharacterProgression(catalog, {
    class: "fighter",
    classHistory: ["bard","fighter"],
    classLevels: { fighter: 1, bard: 1 },
    classOrder: ["bard", "fighter"],
    subclasses: {},
    baseAbilityScores: { str: 15, dex: 15, con: 10, int: 10, wis: 10, cha: 15 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [],
    level: 2,
    xp: 900
  });
  assert.equal(result.valid, false);
  assert.ok(result.errors.some(error => error.includes("ilk alınan sınıf")), result.errors.join("; "));
  assert.throws(
    () => deriveCharacterProgression(catalog, {
      class: "fighter",
      classLevels: { fighter: 1, savasci: 1 },
      classOrder: ["fighter"],
      level: 2,
      xp: 900
    }),
    /aynı sınıf birden fazla kez/
  );
});

test("çoklu sınıfta Zırhsız Savunma yalnızca ilk kazanılan kaynaktan gelir", () => {
  const barbarianFirst = deriveCharacterProgression(catalog, {
    class: "barbarian",
    classHistory: ["barbarian","monk"],
    classLevels: { barbarian: 1, monk: 1 },
    classOrder: ["barbarian", "monk"],
    baseAbilityScores: { str: 14, dex: 14, con: 10, int: 10, wis: 14, cha: 10 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [],
    level: 2,
    xp: 300
  });
  assert.ok(barbarianFirst.classes.barbarian.derived.unarmoredDefense);
  assert.equal(barbarianFirst.classes.monk.derived.unarmoredDefense, undefined);
  assert.deepEqual(barbarianFirst.classes.monk.derived.suppressedMulticlassFeatures, ["unarmored_defense"]);
  assert.equal(barbarianFirst.classes.monk.features.some(feature => feature.name === "Zırhsız Savunma"), false);

  const monkFirst = deriveCharacterProgression(catalog, {
    class: "monk",
    classHistory: ["monk","barbarian"],
    classLevels: { monk: 1, barbarian: 1 },
    classOrder: ["monk", "barbarian"],
    baseAbilityScores: { str: 14, dex: 14, con: 10, int: 10, wis: 14, cha: 10 },
    racialBonuses: { str: 0, dex: 0, con: 0, int: 0, wis: 0, cha: 0 },
    asiChoices: [],
    level: 2,
    xp: 300
  });
  assert.ok(monkFirst.classes.monk.derived.unarmoredDefense);
  assert.equal(monkFirst.classes.barbarian.derived.unarmoredDefense, undefined);
  assert.deepEqual(monkFirst.classes.barbarian.derived.suppressedMulticlassFeatures, ["unarmored_defense"]);
});

test("çoklu sınıf önkoşulu ve XP/seviye uyuşmazlığı reddedilir", () => {
  const lowStats = {
    class: "Fighter",
    classHistory: ["fighter","fighter","fighter","wizard"],
    classLevels: { fighter: 3, wizard: 1 },
    classOrder: ["fighter", "wizard"],
    subclasses: { fighter: "Şampiyon", wizard: "Abjuration Okulu" },
    baseAbilityScores: { str: 10, dex: 10, con: 10, int: 10, wis: 10, cha: 10 },
    asiChoices: [],
    level: 4,
    xp: 2700
  };
  const prerequisite = validateCharacterProgression(catalog, lowStats);
  assert.equal(prerequisite.valid, false);
  assert.ok(prerequisite.errors.some(error => error.includes("giriş anında önkoşullar")), prerequisite.errors.join("; "));

  const mismatch = validateCharacterProgression(catalog, {
    ...baseCharacter("fighter", 1),
    classLevels: { fighter: 2 },
    classOrder: ["fighter"],
    xp: 0,
    level: 2
  });
  assert.equal(mismatch.valid, false);
  assert.ok(mismatch.errors.some(error => error.includes("classLevels toplamı")));
});

test("Düzenbaz 2014 sınıf becerileri ve Uzmanlık seçimleri sunucu ilerleme doğrulamasından geçer", () => {
  const rogueSkills = ["acrobatics", "athletics", "insight", "stealth"];
  const levelOne = validateCharacterProgression(catalog, {
    ...baseCharacter("rogue", 1),
    classSkillProficiencies: rogueSkills,
    backgroundSkillProficiencies: ["perception"],
    subclass: "Hırsız",
    classChoices: { rogue: { expertise: ["stealth", "perception"] } }
  });
  assert.equal(levelOne.valid, true, levelOne.errors.join("; "));
  assert.equal(levelOne.readyToCommit, true, JSON.stringify(levelOne.pendingChoices));
  assert.equal(levelOne.pendingChoices.some(choice =>
    choice.type === "rogue_class_skills" || choice.type === "rogue_expertise"), false);

  const levelSixMissingBonusExpertise = validateCharacterProgression(catalog, {
    ...baseCharacter("rogue", 6),
    classSkillProficiencies: rogueSkills,
    backgroundSkillProficiencies: ["perception"],
    subclass: "Hırsız",
    classChoices: { rogue: { expertise: ["stealth", "perception"] } }
  });
  assert.equal(levelSixMissingBonusExpertise.valid, true, levelSixMissingBonusExpertise.errors.join("; "));
  assert.equal(levelSixMissingBonusExpertise.readyToCommit, false);
  assert.ok(levelSixMissingBonusExpertise.pendingChoices.some(choice =>
    choice.type === "rogue_expertise" && choice.classLevel === 6 && choice.expected === 4 && choice.selected === 2));

  const levelSix = validateCharacterProgression(catalog, {
    ...baseCharacter("rogue", 6),
    classSkillProficiencies: rogueSkills,
    backgroundSkillProficiencies: ["perception"],
    subclass: "Hırsız",
    classChoices: { rogue: { expertise: ["stealth", "perception", "acrobatics", "athletics"] } }
  });
  assert.equal(levelSix.valid, true, levelSix.errors.join("; "));
  assert.equal(levelSix.readyToCommit, true, JSON.stringify(levelSix.pendingChoices));

  const missing = validateCharacterProgression(catalog, {
    ...baseCharacter("rogue", 1),
    subclass: "Hırsız",
    classSkillProficiencies: [],
    classChoices: { rogue: { expertise: [] } }
  });
  assert.equal(missing.valid, true, missing.errors.join("; "));
  assert.equal(missing.readyToCommit, false);
  assert.ok(missing.pendingChoices.some(choice => choice.type === "rogue_class_skills" && choice.expected === 4));
  assert.ok(missing.pendingChoices.some(choice => choice.type === "rogue_expertise" && choice.expected === 2));
  assert.equal(missing.pendingChoices.some(choice => choice.type === "subclass"), false);
  assert.equal(missing.pendingChoices.some(choice => choice.type === "asi_or_feat"), false);

  const unproficientExpertise = validateCharacterProgression(catalog, {
    ...baseCharacter("rogue", 1),
    classSkillProficiencies: rogueSkills,
    classChoices: { rogue: { expertise: ["deception", "stealth"] } }
  });
  assert.equal(unproficientExpertise.valid, false);
  assert.ok(unproficientExpertise.errors.some(error => error.includes("zaten yetkin")), unproficientExpertise.errors.join("; "));

  const offClassButProficientExpertise = validateCharacterProgression(catalog, {
    ...baseCharacter("rogue", 1),
    classSkillProficiencies: rogueSkills,
    backgroundSkillProficiencies: ["history"],
    classChoices: { rogue: { expertise: ["history", rogueSkills[0]] } }
  });
  assert.equal(offClassButProficientExpertise.valid, true, offClassButProficientExpertise.errors.join("; "));
  assert.equal(offClassButProficientExpertise.readyToCommit, true);

  const invalidClassSkill = validateCharacterProgression(catalog, {
    ...baseCharacter("rogue", 1),
    classSkillProficiencies: ["history", ...rogueSkills.slice(1)],
    backgroundSkillProficiencies: ["perception"],
    classChoices: { rogue: { expertise: ["history", rogueSkills[0]] } }
  });
  assert.equal(invalidClassSkill.valid, false);
  assert.ok(invalidClassSkill.errors.some(error => error.includes("sınıf becerileri")));
});

test("Düzenbaz 15. seviyede Kaygan Zihin ile Bilgelik kurtarış yeterliliği kazanır", () => {
  const rogue14 = deriveCharacterProgression(catalog, {
    ...baseCharacter("rogue", 14),
    subclass: "Hırsız",
    classSkillProficiencies: ["acrobatics", "athletics", "insight", "stealth"],
    classChoices: { rogue: { expertise: ["stealth", "acrobatics"] } }
  });
  assert.deepEqual(rogue14.savingThrowProficiencies, ["dexterity", "intelligence"]);
  const rogue15 = deriveCharacterProgression(catalog, {
    ...baseCharacter("rogue", 15),
    subclass: "Hırsız",
    classSkillProficiencies: ["acrobatics", "athletics", "insight", "stealth"],
    classChoices: { rogue: { expertise: ["stealth", "acrobatics", "athletics", "insight"] } }
  });
  assert.deepEqual(rogue15.savingThrowProficiencies, ["dexterity", "intelligence", "wisdom"]);
  assert.deepEqual(rogue15.classes.rogue.savingThrows, ["dexterity", "intelligence", "wisdom"]);
});

test("çoklu sınıf Düzenbaz 15. seviyeye ulaştığında Kaygan Zihin Bilgelik kurtarışına eklenir", () => {
  const character = {
    ...baseCharacter("fighter", 20),
    classLevels: { fighter: 5, rogue: 15 },
    classHistory: ["fighter", "fighter", "fighter", "fighter", "fighter",
      "rogue", "rogue", "rogue", "rogue", "rogue",
      "rogue", "rogue", "rogue", "rogue", "rogue",
      "rogue", "rogue", "rogue", "rogue", "rogue"],
    classOrder: ["fighter", "rogue"],
    classSkillProficiencies: ["acrobatics", "athletics", "insight", "stealth"],
    classChoices: {
      fighter: {},
      rogue: { expertise: ["stealth", "acrobatics", "athletics", "insight"] }
    },
    asiChoices: [
      { class: "fighter", classLevel: 4, type: "feat", featId: "test_feat" },
      { class: "rogue", classLevel: 4, type: "feat", featId: "test_feat" },
      { class: "rogue", classLevel: 8, type: "feat", featId: "test_feat" }
    ]
  };
  const progression = deriveCharacterProgression(catalog, character);
  assert.ok(progression.savingThrowProficiencies.includes("wisdom"));
  assert.ok(progression.classes.rogue.savingThrows.includes("wisdom"));
});

test("eksik ASI, alt sınıf veya Sehhar seçimi hazır duruma geçmeyi engeller", () => {
  const noAsi = validateCharacterProgression(catalog, {
    ...baseCharacter("fighter", 4),
    asiChoices: []
  });
  assert.equal(noAsi.valid, true);
  assert.equal(noAsi.readyToCommit, false);
  assert.equal(noAsi.pendingChoices[0].type, "asi_or_feat");

  const noSubclass = validateCharacterProgression(catalog, {
    ...baseCharacter("rogue", 3),
    subclass: null
  });
  assert.equal(noSubclass.valid, true);
  assert.equal(noSubclass.readyToCommit, false);
  assert.ok(noSubclass.pendingChoices.some(choice => choice.type === "subclass"));

  const warlock = validateCharacterProgression(catalog, {
    ...baseCharacter("warlock", 3),
    classChoices: { warlock: { invocations: ["agonizing_blast", "devils_sight"] } }
  });
  assert.equal(warlock.readyToCommit, false);
  assert.ok(warlock.pendingChoices.some(choice => choice.type === "pact_boon"));
});

test("legacy abilityScores kayıtlarında ırk/ASI bonusları ikinci kez eklenmez", () => {
  const progression = deriveCharacterProgression(catalog, {
    class: "fighter",
    level: 1,
    xp: 0,
    abilityScores: { str: 16, dex: 12, con: 14, int: 10, wis: 10, cha: 8 },
    racialBonuses: { str: 2, dex: 0, con: 0, int: 0, wis: 0, cha: 0 }
  });
  assert.equal(progression.abilityScores.strength, 16);
  assert.equal(progression.abilityScores.constitution, 14);
});

test("kaynakta izin verilmeyen büyü alt sınıfı normal büyü tablosu alamaz", () => {
  const fighter = deriveCharacterProgression(catalog, {
    ...baseCharacter("fighter", 7),
    subclass: "Şampiyon"
  });
  assert.equal(fighter.spellcasting.byClass.fighter, undefined);
});
