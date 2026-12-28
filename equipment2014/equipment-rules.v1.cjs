(function attachEquipmentRules(root, factory) {
  'use strict';
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  if (root) root.GM_MASASI_EQUIPMENT_RULES_V1 = api;
})(typeof globalThis !== 'undefined' ? globalThis : this, function createEquipmentRules() {
  'use strict';

  const ABILITY_ALIASES = Object.freeze({
    str: 'str', strength: 'str', kuvvet: 'str',
    dex: 'dex', dexterity: 'dex', çeviklik: 'dex', ceviklik: 'dex'
  });
  const ROLL_TYPES = new Set(['ability-check', 'saving-throw', 'attack-roll', 'initiative']);

  function finiteNumber(value, fallback = 0) {
    const number = Number(value);
    return Number.isFinite(number) ? number : fallback;
  }

  function normalizeArmorType(value) {
    const type = String(value ?? '').trim().toLocaleLowerCase('tr-TR');
    if (['hafif', 'light'].includes(type)) return 'light';
    if (['orta', 'medium'].includes(type)) return 'medium';
    if (['ağır', 'agir', 'heavy'].includes(type)) return 'heavy';
    return '';
  }

  /** D&D 5e (2014) armor base AC calculation, before shields and other bonuses. */
  function armorClassFromArmor({ baseAC = 10, armorType, dexModifier = 0 } = {}) {
    const base = finiteNumber(baseAC, 10);
    const dex = finiteNumber(dexModifier, 0);
    const type = normalizeArmorType(armorType);
    let appliedDex = 0;
    if (type === 'light') appliedDex = dex;
    else if (type === 'medium') appliedDex = Math.min(dex, 2);
    // Heavy armor does not add or subtract the Dexterity modifier.
    return Object.freeze({
      baseAC: base,
      armorType: type || 'unknown',
      dexModifierApplied: appliedDex,
      value: base + appliedDex
    });
  }

  /** Heavy armor's Strength speed penalty; Mithral and lineage exceptions are honored. */
  function hasStrengthRequirementPenalty({
    armorType,
    requiredStrength = 0,
    strength = 10,
    effects = {},
    speedIgnoresHeavyArmor = false
  } = {}) {
    const required = Math.max(0, finiteNumber(requiredStrength, 0));
    const score = finiteNumber(strength, 10);
    return normalizeArmorType(armorType) === 'heavy'
      && required > 0
      && score < required
      && speedIgnoresHeavyArmor !== true
      && effects?.ignoreStrengthRequirement !== true;
  }

  /** Whether the worn armor imposes Stealth disadvantage (Mithral exception included). */
  function hasStealthDisadvantage({ armor, effects = {} } = {}) {
    if (!armor || (armor.stealthDisadvantage !== true && armor.stealth !== true)) return false;
    return effects?.noStealthDisadvantage !== true;
  }

  /** Shared armor/shield proficiency consequences from the 2014 PHB. */
  function resolveArmorProficiency({
    armorType = '',
    hasArmor = !!String(armorType ?? '').trim(),
    armorProficient = true,
    hasShield = false,
    shieldProficient = true
  } = {}) {
    const untrainedArmor = hasArmor === true && armorProficient !== true;
    const untrainedShield = hasShield === true && shieldProficient !== true;
    const nonProficient = untrainedArmor || untrainedShield;
    return Object.freeze({
      untrainedArmor,
      untrainedShield,
      nonProficient,
      spellcastingBlocked: nonProficient
    });
  }

  function resolveArmorRuleState({
    armor = null,
    armorProficient = true,
    shield = null,
    shieldProficient = true,
    armorEffects = {},
    strength = 10,
    speedIgnoresHeavyArmor = false
  } = {}) {
    const proficiency = resolveArmorProficiency({
      armorType: armor?.armorType || '',
      hasArmor: !!armor,
      armorProficient,
      hasShield: !!shield,
      shieldProficient
    });
    return Object.freeze({
      ...proficiency,
      stealthDisadvantage: hasStealthDisadvantage({ armor, effects: armorEffects }),
      strengthRequirementPenalty: hasStrengthRequirementPenalty({
        armorType: armor?.armorType,
        requiredStrength: armor?.strengthRequirement,
        strength,
        effects: armorEffects,
        speedIgnoresHeavyArmor
      })
    });
  }

  function normalizeSizeCategory(value) {
    const size = String(value ?? '').trim().toLocaleLowerCase('tr-TR');
    if (['minik', 'tiny'].includes(size)) return 'tiny';
    if (['küçük', 'kucuk', 'small'].includes(size)) return 'small';
    if (['orta', 'medium'].includes(size)) return 'medium';
    if (['büyük', 'buyuk', 'large'].includes(size)) return 'large';
    if (['çok büyük', 'cok buyuk', 'huge'].includes(size)) return 'huge';
    if (['devasa', 'gargantuan'].includes(size)) return 'gargantuan';
    return 'medium';
  }

  function sizeCarryMultiplier(sizeCategory) {
    const size = normalizeSizeCategory(sizeCategory);
    if (size === 'tiny') return 0.5;
    if (size === 'small' || size === 'medium') return 1;
    if (size === 'large') return 2;
    if (size === 'huge') return 4;
    return 8;
  }

  /** Standard D&D 5e (2014) coin weight: 50 coins weigh 1 lb. */
  function currencyWeightLb(currency = {}) {
    const totalCoins = Object.values(currency && typeof currency === 'object' ? currency : {})
      .reduce((sum, value) => sum + Math.max(0, finiteNumber(value, 0)), 0);
    return totalCoins / 50;
  }
  /** Sum personal carried equipment and coins; exclude whole mounts, vehicles and mount-armor multipliers. */
  function equipmentCarryWeight(items = [], currency = {}) {
    const nonPersonalModes = new Set(['mount', 'vehicle', 'mount_armor_multiplier']);
    const itemWeight = (Array.isArray(items) ? items : []).reduce((sum, item) => {
      if (nonPersonalModes.has(String(item?.carryWeightMode || ''))) return sum;
      const weight = item?.weightKnown === false ? 0 : Math.max(0, finiteNumber(item?.weight, 0));
      const quantity = Math.max(0, finiteNumber(item?.quantity, 1));
      return sum + weight * quantity;
    }, 0);
    return itemWeight + currencyWeightLb(currency);
  }
  /**
   * D&D 5e (2014) standard carrying limits.
   * Optional variant encumbrance is reported separately and never enabled implicitly.
   */
  function calculateCarryCapacity({
    strength = 10,
    size = 'Orta',
    carriedWeightLb = 0,
    variantEncumbrance = false
  } = {}) {
    const score = Math.max(1, finiteNumber(strength, 10));
    const weight = Math.max(0, finiteNumber(carriedWeightLb, 0));
    const sizeCategory = normalizeSizeCategory(size);
    const multiplier = sizeCarryMultiplier(sizeCategory);
    const carryingCapacityLb = score * 15 * multiplier;
    const pushDragLiftCapacityLb = score * 30 * multiplier;
    const overCapacity = weight > carryingCapacityLb;
    const variantState = !variantEncumbrance
      ? 'disabled'
      : weight > score * 10
        ? 'heavily_encumbered'
        : weight > score * 5
          ? 'encumbered'
          : 'unencumbered';
    const variantSpeedPenaltyFt = variantState === 'heavily_encumbered' ? 20
      : variantState === 'encumbered' ? 10 : 0;
    return Object.freeze({
      strength: score,
      size: sizeCategory,
      sizeMultiplier: multiplier,
      carriedWeightLb: weight,
      carryingCapacityLb,
      pushDragLiftCapacityLb,
      remainingCapacityLb: Math.max(0, carryingCapacityLb - weight),
      overCapacity,
      overCapacityByLb: Math.max(0, weight - carryingCapacityLb),
      withinPushDragLiftLimit: weight <= pushDragLiftCapacityLb,
      variantEncumbrance: Object.freeze({
        enabled: variantEncumbrance === true,
        state: variantState,
        speedPenaltyFt: variantSpeedPenaltyFt,
        disadvantageAbilities: variantState === 'heavily_encumbered' ? ['str', 'dex', 'con'] : []
      })
    });
  }

  /** True when the non-proficiency rule affects this particular d20 roll. */
  function armorDisadvantageForRoll({ nonProficient = false, ability, rollType } = {}) {
    const normalizedAbility = ABILITY_ALIASES[String(ability ?? '').trim().toLocaleLowerCase('tr-TR')];
    return nonProficient === true
      && ROLL_TYPES.has(String(rollType ?? '').trim())
      && (normalizedAbility === 'str' || normalizedAbility === 'dex');
  }

  return Object.freeze({
    version: 1,
    normalizeArmorType,
    armorClassFromArmor,
    hasStrengthRequirementPenalty,
    hasStealthDisadvantage,
    resolveArmorProficiency,
    resolveArmorRuleState,
    armorDisadvantageForRoll,
    normalizeSizeCategory,
    sizeCarryMultiplier,
    calculateCarryCapacity,
    currencyWeightLb,
    equipmentCarryWeight
  });
});
