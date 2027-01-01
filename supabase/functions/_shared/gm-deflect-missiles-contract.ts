export type DeflectMissileEffect = {
  type: unknown;
  source_actor_id: unknown;
  missile_context: unknown;
  [key: string]: unknown;
};

type MissileContext = {
  attack_kind: unknown;
  missile_name: unknown;
  missile_catchable?: unknown;
  weapon_name?: unknown;
  magical?: unknown;
  damage_dice_formula?: unknown;
  [key: string]: unknown;
};

const DAMAGE_DICE_FORMULA = /^(?:[1-9]|10)d(?:4|6|8|10|12|20)$/i;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function hasOnlyKeys(value: Record<string, unknown>, allowed: readonly string[]): boolean {
  return Object.keys(value).every((key) => allowed.includes(key));
}

/**
 * Validates the untrusted nested context used to open a server-owned
 * Deflect Missiles reaction window for a GM-resolved ranged weapon hit.
 */
export function isValidDeflectMissileEffect(value: unknown): value is DeflectMissileEffect {
  if (!isRecord(value) || value.type !== "damage" ||
      typeof value.source_actor_id !== "string" || !value.source_actor_id.trim() ||
      !isRecord(value.missile_context)) {
    return false;
  }

  const missile = value.missile_context as MissileContext;
  if (!hasOnlyKeys(missile, [
    "attack_kind",
    "missile_name",
    "missile_catchable",
    "weapon_name",
    "magical",
    "damage_dice_formula",
  ]) ||
      missile.attack_kind !== "ranged_weapon" ||
      typeof missile.missile_name !== "string" ||
      !missile.missile_name.trim() ||
      missile.missile_name.length > 100 ||
      (missile.missile_catchable !== undefined && typeof missile.missile_catchable !== "boolean") ||
      (missile.magical !== undefined && typeof missile.magical !== "boolean") ||
      (missile.weapon_name !== undefined &&
        (typeof missile.weapon_name !== "string" || missile.weapon_name.length > 100)) ||
      (missile.damage_dice_formula !== undefined &&
        (typeof missile.damage_dice_formula !== "string" ||
         !DAMAGE_DICE_FORMULA.test(missile.damage_dice_formula))) ||
      (missile.missile_catchable === true &&
        (typeof missile.damage_dice_formula !== "string" ||
         !DAMAGE_DICE_FORMULA.test(missile.damage_dice_formula)))) {
    return false;
  }

  return true;
}
