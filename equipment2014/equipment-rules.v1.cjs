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


  const HEAVY_WEAPON_PROPERTY_CODES = new Set(['H', 'HEAVY', 'AĞIR', 'AGIR']);

  function normalizeWeaponProperties(properties = []) {
    const values = Array.isArray(properties) ? properties : [];
    return [...new Set(values.map(value =>
      String(value ?? '').trim().toLocaleUpperCase('tr-TR')
    ).filter(Boolean))];
  }

  function isHeavyWeapon(weaponOrProperties = []) {
    const properties = Array.isArray(weaponOrProperties)
      ? weaponOrProperties
      : weaponOrProperties?.properties
        || weaponOrProperties?.snapshot?.properties
        || [];
    return normalizeWeaponProperties(properties)
      .some(property => HEAVY_WEAPON_PROPERTY_CODES.has(property));
  }

  /** 2014 PHB: Small creatures have disadvantage with Heavy weapons. */
  function heavyWeaponSizeDisadvantage({ weaponProperties = [], size = '' } = {}) {
    return isHeavyWeapon(weaponProperties) && normalizeSizeCategory(size) === 'small';
  }

  /**
   * Resolve one d20 mode from the GM-requested mode and all rule-derived
   * disadvantage sources. Multiple sources do not stack. One advantage and
   * one or more disadvantages cancel to a normal roll.
   */
  function resolveAttackRollMode(requestedMode = 'normal', disadvantageSources = []) {
    const base = String(requestedMode ?? 'normal').trim().toLocaleLowerCase('en-US');
    if (!['normal', 'advantage', 'disadvantage'].includes(base)) {
      throw new TypeError('requestedMode must be normal, advantage, or disadvantage');
    }
    const hasDisadvantage = Array.isArray(disadvantageSources)
      ? disadvantageSources.some(Boolean)
      : disadvantageSources === true;
    if (!hasDisadvantage) return base;
    return base === 'advantage' ? 'normal' : 'disadvantage';
  }

  function sizeCarryMultiplier(sizeCategory) {
    const size = normalizeSizeCategory(sizeCategory);
    if (size === 'tiny') return 0.5;
    if (size === 'small' || size === 'medium') return 1;
    if (size === 'large') return 2;
    if (size === 'huge') return 4;
    return 8;
  }

  const COIN_COPPER_VALUES = Object.freeze({ cp: 1, sp: 10, ep: 50, gp: 100, pp: 1000 });

  /** Calculate value in copper without mutating or exchanging the stored denominations. */
  function coinValueInCopper(coins = {}) {
    if (!coins || typeof coins !== 'object' || Array.isArray(coins)) throw new TypeError('Coins must be an object.');
    let total = 0;
    for (const [denomination, rawAmount] of Object.entries(coins)) {
      if (!Object.prototype.hasOwnProperty.call(COIN_COPPER_VALUES, denomination)) throw new RangeError(`Unknown coin denomination: ${denomination}`);
      const amount = Number(rawAmount);
      if (!Number.isSafeInteger(amount) || amount < 0) throw new RangeError(`Invalid coin count for ${denomination}`);
      total += amount * COIN_COPPER_VALUES[denomination];
      if (!Number.isSafeInteger(total)) throw new RangeError('Coin value exceeds safe integer range.');
    }
    return total;
  }

  /** Parse a single Kanguen price label such as '2 gp' or '5cp'; missing prices stay null. */
  function parseCoinPriceToCopper(value) {
    const text = String(value ?? '').trim();
    if (!text || text === '-' || text === '—') return null;
    const match = text.match(/^(\d+)\s*(cp|sp|ep|gp|pp)$/i);
    if (!match) return null;
    const amount = Number(match[1]);
    if (!Number.isSafeInteger(amount)) return null;
    return amount * COIN_COPPER_VALUES[match[2].toLowerCase()];
  }

  /** Produce a display-only denomination breakdown; it does not change a character's balance. */
  function formatCopperValue(copper) {
    const value = Number(copper);
    if (!Number.isSafeInteger(value) || value < 0) throw new RangeError('Copper value must be a non-negative safe integer.');
    let remaining = value;
    const result = {};
    for (const denomination of ['pp', 'gp', 'ep', 'sp', 'cp']) {
      const amount = Math.floor(remaining / COIN_COPPER_VALUES[denomination]);
      result[denomination] = amount;
      remaining -= amount * COIN_COPPER_VALUES[denomination];
    }
    return Object.freeze(result);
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
  function containerWeightLimitLb(container) {
    const capacity = container?.containerCapacity && typeof container.containerCapacity === 'object'
      ? container.containerCapacity
      : container?.snapshot?.containerCapacity;
    const limit = Number(capacity?.maxWeightLb);
    return Number.isFinite(limit) && limit > 0 ? limit : null;
  }

  function knownItemWeightLb(item) {
    if (item?.weightKnown === false) return null;
    const weight = Number(item?.weight);
    if (!Number.isFinite(weight) || weight < 0) return null;
    if (item?.weightKnown !== true && weight === 0) return null;
    return weight;
  }

  /**
   * Validate simple, non-nested item storage in containers with a source-defined
   * weight limit. Unknown item weights are rejected instead of guessed.
   */
  function validateContainerAssignments(items = []) {
    const list = Array.isArray(items) ? items : [];
    const byId = new Map(list.map(item => [String(item?.instanceId || ''), item]));
    const grouped = new Map();
    const errors = [];
    for (const item of list) {
      const parentId = String(item?.containerInstanceId || '');
      if (!parentId) continue;
      const itemId = String(item?.instanceId || '');
      const parent = byId.get(parentId);
      const label = String(item?.name || itemId || 'Eşya');
      if (!parent) { errors.push({ code: 'missing_container', itemId, containerId: parentId, message: `${label}: yerleştirildiği kap envanterde bulunamadı.` }); continue; }
      if (parentId === itemId) { errors.push({ code: 'self_container', itemId, containerId: parentId, message: `${label}: bir eşya kendisinin içine yerleştirilemez.` }); continue; }
      if (item?.equippedSlot) { errors.push({ code: 'equipped_item', itemId, containerId: parentId, message: `${label}: kuşanılmış eşya kap içine yerleştirilemez.` }); continue; }
      if (item?.containerCapacity || item?.snapshot?.containerCapacity) { errors.push({ code: 'nested_container', itemId, containerId: parentId, message: `${label}: bu sürümde kaplar başka kapların içine yerleştirilemez.` }); continue; }
      const limit = containerWeightLimitLb(parent);
      if (limit === null) { errors.push({ code: 'unsupported_container', itemId, containerId: parentId, message: `${label}: bu kabın kaynakta doğrulanabilir bir eşya ağırlık sınırı yok.` }); continue; }
      const weight = knownItemWeightLb(item);
      if (weight === null) { errors.push({ code: 'unknown_item_weight', itemId, containerId: parentId, message: `${label}: ağırlığı kaynakta belirtilmediği için kap sınırı doğrulanamıyor.` }); continue; }
      const group = grouped.get(parentId) || { containerId: parentId, containerName: String(parent?.name || 'Kap'), weightLb: 0, limitLb: limit, itemCount: 0 };
      group.weightLb += weight * Math.max(0, finiteNumber(item?.quantity, 1));
      group.itemCount += 1;
      grouped.set(parentId, group);
    }
    for (const summary of grouped.values()) {
      if (summary.weightLb > summary.limitLb) {
        errors.push({ code: 'container_over_capacity', itemId: '', containerId: summary.containerId, message: `${summary.containerName}: içindeki eşyalar ${summary.weightLb} lb; kaynak sınırı ${summary.limitLb} lb.` });
      }
    }
    return Object.freeze({ valid: errors.length === 0, errors, containers: [...grouped.values()].map(x => Object.freeze({ ...x, remainingLb: Math.max(0, x.limitLb - x.weightLb), overCapacity: x.weightLb > x.limitLb })) });
  }

  function containerStorageEligibility(item, container) {
    const itemId = String(item?.instanceId || '');
    const containerId = String(container?.instanceId || '');
    if (!containerId || itemId === containerId) return Object.freeze({ ok: false, reason: 'Bir kap kendisinin içine konamaz.' });
    if (item?.equippedSlot) return Object.freeze({ ok: false, reason: 'Kuşanılmış eşya kap içine konamaz.' });
    if (['mount', 'vehicle', 'mount_armor_multiplier'].includes(String(item?.carryWeightMode || ''))) return Object.freeze({ ok: false, reason: 'Binek, araç veya binek zırhı kişisel kap içine konamaz.' });
    if (item?.containerCapacity || item?.snapshot?.containerCapacity) return Object.freeze({ ok: false, reason: 'Bu sürümde iç içe kap desteklenmiyor.' });
    if (containerWeightLimitLb(container) === null) return Object.freeze({ ok: false, reason: 'Bu kabın doğrulanabilir bir pound sınırı yok.' });
    if (knownItemWeightLb(item) === null) return Object.freeze({ ok: false, reason: 'Eşyanın kaynak ağırlığı bilinmiyor; kapasite doğrulanamaz.' });
    return Object.freeze({ ok: true, reason: '' });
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


  function normalizedEquipmentName(value) {
    return String(value ?? '')
      .toLocaleLowerCase('tr-TR')
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .replace(/ı/g, 'i')
      .replace(/[^a-z0-9]+/g, ' ')
      .trim();
  }

  function itemCategory(item) {
    return String(item?.category || item?.snapshot?.category || '').toLocaleLowerCase('tr-TR');
  }

  function weaponAmmunitionFamily(weapon) {
    const properties = Array.isArray(weapon?.properties) ? weapon.properties
      : Array.isArray(weapon?.snapshot?.properties) ? weapon.snapshot.properties : [];
    if (!properties.map(String).includes('A')) return '';
    const source = normalizedEquipmentName([
      weapon?.weaponSourceName, weapon?.snapshot?.weaponSourceName,
      weapon?.name, weapon?.snapshot?.name, weapon?.catalogId, weapon?.id
    ].filter(Boolean).join(' '));
    if (/blowgun|ufleme tufegi|igne tufegi/.test(source)) return 'blowgun_needle';
    if (/crossbow|arbalet|civata/.test(source)) return 'crossbow_bolt';
    if (/longbow|shortbow|(^| )bow($| )|yay/.test(source)) return 'arrow';
    if (/sling|sapan/.test(source)) return 'sling_bullet';
    return 'unknown';
  }

  function ammunitionFamily(ammunition) {
    if (itemCategory(ammunition) !== 'ammunition') return '';
    const source = normalizedEquipmentName([
      ammunition?.weaponSourceName, ammunition?.snapshot?.weaponSourceName,
      ammunition?.name, ammunition?.snapshot?.name,
      ammunition?.catalogId, ammunition?.id
    ].filter(Boolean).join(' '));
    if (/blowgun needle|needle|ufleme igne|igne tufegi/.test(source)) return 'blowgun_needle';
    if (/crossbow bolt|arbalet oku|arbalet civata|civata/.test(source)) return 'crossbow_bolt';
    if (/sling bullet|sapan tasi|sapan mermi/.test(source)) return 'sling_bullet';
    if (/(^| )arrow(s)?( |$)|(^| )ok(lar)?( |$)/.test(source)) return 'arrow';
    return '';
  }

  function findMatchingWeaponAmmunition(items, weapon) {
    const family = weaponAmmunitionFamily(weapon);
    if (!family) return Object.freeze({ required: false, family: '', ammunition: null, reason: '' });
    if (family === 'unknown') return Object.freeze({
      required: true, family, ammunition: null, reason: 'unsupported_weapon_family'
    });
    const available = (Array.isArray(items) ? items : [])
      .filter(item => itemCategory(item) === 'ammunition' && finiteNumber(item?.quantity, 0) > 0);
    const ammunition = available.find(item => ammunitionFamily(item) === family) || null;
    if (ammunition) return Object.freeze({ required: true, family, ammunition, reason: '' });
    return Object.freeze({
      required: true, family, ammunition: null,
      reason: available.length ? 'incompatible_ammunition' : 'missing_ammunition'
    });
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
    normalizeWeaponProperties,
    isHeavyWeapon,
    heavyWeaponSizeDisadvantage,
    resolveAttackRollMode,
    sizeCarryMultiplier,
    calculateCarryCapacity,
    coinCopperValues: COIN_COPPER_VALUES,
    coinValueInCopper,
    parseCoinPriceToCopper,
    formatCopperValue,
    currencyWeightLb,
    equipmentCarryWeight,
    containerWeightLimitLb,
    knownItemWeightLb,
    validateContainerAssignments,
    containerStorageEligibility,
    normalizedEquipmentName,
    weaponAmmunitionFamily,
    ammunitionFamily,
    findMatchingWeaponAmmunition
  });
});
