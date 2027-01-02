import progressionCatalog from "../_shared/character-progression/classes.v1.json" with { type: "json" };
import { deriveCharacterProgression, xpLevelForXp } from "../_shared/character-progression/progression-engine.v1.mjs";

type Obj = Record<string, unknown>;
type EnvReader = (name: string) => string | undefined;
type Deps = { env?: EnvReader; fetch?: typeof fetch };

class SaveError extends Error {
  constructor(readonly status: number, readonly code: string, message: string) {
    super(message);
    this.name = "SaveError";
  }
}

const MAX_BODY_BYTES = 3 * 1024 * 1024;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ROOM_RE = /^[A-Z0-9][A-Z0-9_-]{2,31}$/;
const ALIASES: Record<string, string[]> = {
  barbarian: ["barbarian", "barbar"],
  bard: ["bard", "ozan"],
  cleric: ["cleric", "rahip"],
  druid: ["druid"],
  fighter: ["fighter", "savaşçı", "savasci"],
  monk: ["monk", "keşiş", "keşiş"],
  paladin: ["paladin"],
  ranger: ["ranger", "kolcu"],
  rogue: ["rogue", "düzenbaz", "duzenbaz"],
  sorcerer: ["sorcerer", "büyücü aslı", "buyucu asli"],
  warlock: ["warlock", "sehhar", "sehhâr"],
  wizard: ["wizard", "büyücü", "buyucu"],
};

function isObj(value: unknown): value is Obj {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
function copyObj(value: unknown): Obj {
  return isObj(value) ? structuredClone(value) : {};
}
function norm(value: unknown): string {
  return String(value ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "")
    .toLocaleLowerCase("tr-TR").replace(/ı/g, "i").replace(/[^a-z0-9]+/g, " ").trim();
}
function classKey(value: unknown): string | null {
  const needle = norm(value);
  for (const [key, aliases] of Object.entries(ALIASES)) {
    if (needle === norm(key) || aliases.some(alias => norm(alias) === needle)) return key;
  }
  return null;
}
function activeKeys(value: unknown): string[] {
  if (!isObj(value)) return [];
  return [...new Set(Object.entries(value)
    .filter(([key, level]) => classKey(key) && Number.isInteger(Number(level)) && Number(level) > 0)
    .map(([key]) => classKey(key) as string))];
}
function orderKeys(value: unknown): string[] {
  return Array.isArray(value) ? [...new Set(value.map(classKey).filter((x): x is string => Boolean(x)))] : [];
}
function subclassSelection(character: Obj, key: string): unknown {
  const choices = isObj(character.classChoices) ? character.classChoices : {};
  const scoped = isObj(choices[key]) ? choices[key] as Obj : {};
  const subclasses = isObj(character.subclasses) ? character.subclasses : {};
  return subclasses[key] ?? scoped.subclass ?? scoped.subclassName ?? scoped.subclassId ??
    character.subclass ?? character.subclassName ?? null;
}
function subclassName(value: unknown): string {
  return norm(isObj(value) ? value.name ?? value.id ?? value.shortName : value);
}
function hasCatalogSubclass(key: string, selection: unknown): boolean {
  const wanted = subclassName(selection);
  const definition = (progressionCatalog as any).classes?.[key];
  return (definition?.subclasses ?? []).some((sub: Obj) =>
    [sub.name, sub.shortName, sub.id].filter(x => x != null).map(norm).includes(wanted)
  );
}
function stripCustomSubclass(character: Obj, key: string): string | null {
  const selection = subclassSelection(character, key);
  if (!selection) return null;
  const classChoices = isObj(character.classChoices) ? character.classChoices : {};
  const scoped = isObj(classChoices[key]) ? classChoices[key] as Obj : {};
  const custom = norm(selection) === "custom" || norm(character.subclass) === "custom" ||
    norm((isObj(character.subclasses) ? character.subclasses[key] : null)) === "custom" ||
    norm(scoped.subclass) === "custom";
  if (!custom) {
    if (!hasCatalogSubclass(key, selection)) {
      throw new SaveError(422, "SUBCLASS_NOT_IN_2014_CATALOG",
        "Seçilen alt sınıf Kanguen 1.44.0 (PHB/XGE/SCAG) kataloğunda bulunamadı. Kayıt değiştirilmedi.");
    }
    return null;
  }

  const label = String(character.subclassName ??
    (isObj(selection) ? selection.name ?? selection.shortName : "") ?? "Ev yapımı alt sınıf").trim();
  delete character.subclass;
  delete character.subclassName;
  if (isObj(character.subclasses)) {
    const next = { ...character.subclasses };
    delete next[key];
    character.subclasses = next;
  }
  if (isObj(character.classChoices) && isObj(character.classChoices[key])) {
    const choices = { ...character.classChoices };
    const scopedChoice = { ...(choices[key] as Obj) };
    delete scopedChoice.subclass;
    delete scopedChoice.subclassName;
    delete scopedChoice.subclassId;
    choices[key] = scopedChoice;
    character.classChoices = choices;
  }
  return label || "Ev yapımı alt sınıf";
}
function storedXp(existing: Obj): number {
  const xp = Number(existing.xp);
  if (Number.isInteger(xp) && xp >= 0 && xp <= 99_999_999) return xp;
  const oldLevel = Number(existing.level);
  const thresholds = (progressionCatalog as any).progression?.xpThresholds as number[] | undefined;
  if (Number.isInteger(oldLevel) && oldLevel >= 1 && oldLevel <= 20 && thresholds?.[oldLevel - 1] !== undefined) {
    return thresholds[oldLevel - 1];
  }
  return 0;
}
function stagedCharacter(submitted: Obj, existing: Obj, key: string, xp: number, level: number): Obj {
  const result = structuredClone(submitted);
  for (const field of [
    "classProgressionV1", "classResources", "resources", "classLevels", "classOrder", "classHistory",
    "hitDice", "proficiencyBonus", "savingThrowProficiencies",
  ]) delete result[field];

  result.class = submitted.class ?? existing.class;
  result.xp = xp;
  result.level = level;
  result.classLevels = { [key]: level };
  result.classOrder = [key];
  result.classResources = copyObj(existing.classResources);

  // Preserve the runtime HP value and the existing Hit Die spend ledger.
  // The authoritative maximum HP and current HP are replaced below with the
  // 2014 progression projection before the service-role commit.
  for (const field of ["hp", "maxHp", "hitDie", "hpGains", "hitDiceSpent", "restLog"]) {
    if (Object.prototype.hasOwnProperty.call(existing, field)) result[field] = structuredClone(existing[field]);
    else delete result[field];
  }
  const inventory = copyObj(result.inventoryState);
  const oldInventory = copyObj(existing.inventoryState);
  if (Object.prototype.hasOwnProperty.call(oldInventory, "hitDiceSpent")) {
    inventory.hitDiceSpent = structuredClone(oldInventory.hitDiceSpent);
  } else delete inventory.hitDiceSpent;
  result.inventoryState = inventory;
  return result;
}
function progressionEnvelope(projection: Obj, customSubclass: string | null): Obj {
  const classes = isObj(projection.classes) ? projection.classes : {};
  const staticClasses: Obj = {};
  for (const [key, raw] of Object.entries(classes)) {
    if (!isObj(raw)) continue;
    staticClasses[key] = {
      classLevel: raw.classLevel, name: raw.name, hitDie: raw.hitDie,
      savingThrows: raw.savingThrows, subclass: raw.subclass,
      subclassSource: raw.subclassSource, asiLevels: raw.asiLevels,
      features: raw.features, derived: raw.derived,
      multiclassProficiencies: raw.multiclassProficiencies,
    };
  }
  const pending = Array.isArray(projection.pendingChoices)
    ? projection.pendingChoices.filter((choice: unknown) =>
      !(customSubclass && isObj(choice) && choice.type === "subclass" && choice.classKey === projection.primaryClass))
    : [];
  return {
    sheet: {
      schemaVersion: 1,
      sourceVersion: (progressionCatalog as any).source?.version ?? "1.44.0",
      ruleset: "D&D 5e 2014",
      totalLevel: projection.totalLevel,
      classOrder: projection.classOrder,
      classLevels: projection.classLevels,
      classHistory: projection.classHistory,
      primaryClass: projection.primaryClass,
      proficiencyBonus: projection.proficiencyBonus,
      savingThrowProficiencies: projection.savingThrowProficiencies,
      abilityScores: projection.abilityScores,
      hp: projection.hp,
      maxHp: projection.maxHp,
      hitDie: projection.hitDie,
      hitPointCalculation: projection.hitPointCalculation,
      hitDice: projection.hitDice,
      combatRules: projection.combatRules ?? {},
      features: projection.features,
      featureCount: projection.featureCount,
      classes: staticClasses,
      spellcasting: projection.spellcasting ?? null,
      pendingChoices: pending,
      ...(customSubclass ? {
        unmodeledSubclasses: [{ classKey: projection.primaryClass, name: customSubclass, source: "custom" }],
      } : {}),
    },
    resources: isObj(projection.resources) ? projection.resources : {},
  };
}
async function timedFetch(fetcher: typeof fetch, input: RequestInfo | URL, init: RequestInit): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8_000);
  try {
    return await fetcher(input, { ...init, signal: controller.signal });
  } finally {
    clearTimeout(timer);
  }
}
async function responseJson(response: Response): Promise<unknown> {
  const text = await response.text();
  if (!text) return null;
  try { return JSON.parse(text); } catch { return { message: text.slice(0, 500) }; }
}
async function authUser(fetcher: typeof fetch, url: string, key: string, bearer: string): Promise<string> {
  const response = await timedFetch(fetcher, url.replace(/\/+$/, "") + "/auth/v1/user", {
    method: "GET", headers: { apikey: key, Authorization: bearer }, cache: "no-store",
  });
  const result = await responseJson(response);
  if (!response.ok || !isObj(result) || typeof result.id !== "string" || !UUID_RE.test(result.id)) {
    throw new SaveError(401, "AUTH_REQUIRED", "Oyuncu oturumu doğrulanamadı.");
  }
  // S-02 oyuncuları anonim Auth hesabı kullanır. Kimlik, yalnızca oda üyeliği
  // aynı Auth UID'sine bağlıysa kabul edilir.
  return result.id;
}
async function rpc(
  fetcher: typeof fetch, url: string, key: string, bearer: string, name: string, args: Obj,
): Promise<unknown> {
  const response = await timedFetch(fetcher, url.replace(/\/+$/, "") + "/rest/v1/rpc/" + name, {
    method: "POST",
    headers: { apikey: key, Authorization: bearer, "Content-Type": "application/json", Accept: "application/json" },
    body: JSON.stringify(args),
    cache: "no-store",
  });
  const result = await responseJson(response);
  if (!response.ok) {
    const record = isObj(result) ? result : {};
    const message = String(record.message ?? record.error_description ?? "Veritabanı işlemi başarısız.");
    const sqlState = String(record.code ?? "");
    if (sqlState === "40001" || message.includes("CHARACTER_REVISION_CONFLICT")) {
      throw new SaveError(409, "CHARACTER_REVISION_CONFLICT", "Karakter başka bir işlemle güncellendi. Sayfayı yenileyip tekrar dene.");
    }
    if (sqlState === "42501") throw new SaveError(403, "CHARACTER_SAVE_FORBIDDEN", "Karakter kaydetme yetkisi doğrulanamadı.");
    throw new SaveError(422, "CHARACTER_SAVE_REJECTED", message);
  }
  return result;
}
function json(status: number, body: Obj, origin = "*"): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "Access-Control-Allow-Origin": origin,
      "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
      "Access-Control-Allow-Methods": "POST, OPTIONS",
      Vary: "Origin",
    },
  });
}

export function createHandler(deps: Deps = {}): (request: Request) => Promise<Response> {
  const env = deps.env ?? ((name: string) => Deno.env.get(name));
  const fetcher = deps.fetch ?? fetch;

  return async (request: Request): Promise<Response> => {
    const origin = request.headers.get("Origin") ?? "*";
    if (request.method === "OPTIONS") return json(204, {}, origin);
    if (request.method !== "POST") return json(405, { status: "rejected", error_code: "METHOD_NOT_ALLOWED" }, origin);

    try {
      const url = env("SUPABASE_URL");
      const anonKey = env("SUPABASE_ANON_KEY") ?? env("SUPABASE_PUBLISHABLE_KEY");
      const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY");
      if (!url || !anonKey || !serviceKey) {
        throw new SaveError(500, "SERVER_CONFIGURATION_MISSING", "Karakter kayıt servisi yapılandırılmamış.");
      }

      const bearer = request.headers.get("Authorization") ?? "";
      if (!/^Bearer\s+\S+/i.test(bearer)) throw new SaveError(401, "AUTH_REQUIRED", "Oyuncu oturumu gerekli.");
      const size = Number(request.headers.get("Content-Length") ?? 0);
      if (Number.isFinite(size) && size > MAX_BODY_BYTES) throw new SaveError(413, "REQUEST_TOO_LARGE", "Karakter kaydı çok büyük.");
      const raw = await request.arrayBuffer();
      if (raw.byteLength > MAX_BODY_BYTES) throw new SaveError(413, "REQUEST_TOO_LARGE", "Karakter kaydı çok büyük.");

      let input: unknown;
      try { input = JSON.parse(new TextDecoder().decode(raw)); }
      catch { throw new SaveError(400, "INVALID_JSON", "Karakter kayıt isteği geçerli JSON değil."); }
      if (!isObj(input) || !isObj(input.p_character)) throw new SaveError(400, "INVALID_REQUEST", "Karakter verisi gerekli.");

      const roomCode = String(input.p_room_code ?? "").trim().toUpperCase();
      const invite = String(input.p_invite_key ?? "").trim();
      if (!ROOM_RE.test(roomCode) || !invite || invite.length > 160) {
        throw new SaveError(400, "ROOM_SCOPE_INVALID", "Oda bilgisi doğrulanamadı.");
      }

      const userId = await authUser(fetcher, url, anonKey, bearer);
      const context = await rpc(fetcher, url, anonKey, bearer, "s02_character_save_context_v1", {
        p_code: roomCode, p_invite: invite,
      });
      if (!isObj(context) || !UUID_RE.test(String(context.member_id ?? "")) ||
          typeof context.character_digest !== "string" || !/^[a-f0-9]{32}$/i.test(context.character_digest) ||
          !isObj(context.character)) {
        throw new SaveError(403, "CHARACTER_CONTEXT_INVALID", "Oyuncunun karakter kaydı doğrulanamadı.");
      }

      const existing = copyObj(context.character);
      const submitted = copyObj(input.p_character);
      const chosenClass = submitted.class ?? existing.class;
      const primary = classKey(chosenClass);
      if (!primary) throw new SaveError(422, "CLASS_INVALID", "Kanguen 2014 kataloğunda geçerli bir sınıf seçilmelidir.");
      const oldClass = classKey(existing.class);
      if (oldClass && oldClass !== primary) {
        throw new SaveError(409, "CLASS_CHANGE_NOT_SUPPORTED", "Mevcut karakterin sınıfı bu kayıt akışında değiştirilemez.");
      }

      const active = new Set([
        ...activeKeys(existing.classLevels), ...activeKeys(submitted.classLevels),
        ...orderKeys(existing.classOrder), ...orderKeys(submitted.classOrder), primary,
      ]);
      if (active.size > 1) {
        throw new SaveError(409, "MULTICLASS_SAVE_NOT_YET_SUPPORTED",
          "Çoklu sınıf kataloğu hazır; kayıt ve seviye atlama zinciri henüz çoklu sınıfı desteklemiyor. Kayıt değiştirilmedi.");
      }

      const xp = storedXp(existing);
      const level = xpLevelForXp(progressionCatalog as any, xp);
      const staged = stagedCharacter(submitted, existing, primary, xp, level);
      const projectionInput = structuredClone(staged);
      const customSubclass = stripCustomSubclass(projectionInput, primary);
      projectionInput.class = primary;
      projectionInput.xp = xp;
      projectionInput.level = level;
      projectionInput.classLevels = { [primary]: level };
      projectionInput.classOrder = [primary];
      projectionInput.classResources = copyObj(existing.classResources);

      let projection: Obj;
      try {
        projection = deriveCharacterProgression(progressionCatalog as any, projectionInput) as unknown as Obj;
      } catch (error) {
        throw new SaveError(422, "PROGRESSION_INVALID", String((error as Error)?.message ?? error));
      }
      if (projection.valid !== true) {
        throw new SaveError(422, "PROGRESSION_INVALID",
          Array.isArray(projection.errors) ? projection.errors.join(" ") : "Karakter ilerlemesi doğrulanamadı.");
      }

      if (primary === "rogue") {
        const roguePending = (Array.isArray(projection.pendingChoices) ? projection.pendingChoices : [])
          .filter((choice: unknown) => isObj(choice) &&
            (choice.type === "rogue_class_skills" || choice.type === "rogue_expertise"));
        if (roguePending.length) {
          throw new SaveError(422, "ROGUE_CLASS_CHOICES_PENDING",
            "Düzenbaz kaydedilmeden önce dört sınıf becerisi ve seviyeye göre iki/dört Uzmanlık seçimi tamamlanmalıdır.");
        }

        if (classKey(existing.class) === "rogue") {
          const oldSkills = Array.isArray(existing.classSkillProficiencies) ? existing.classSkillProficiencies : [];
          const nextSkills = Array.isArray(staged.classSkillProficiencies) ? staged.classSkillProficiencies : [];
          const oldChoices = isObj(existing.classChoices) && isObj(existing.classChoices.rogue)
            ? existing.classChoices.rogue as Obj : {};
          const oldExpertise = Array.isArray(oldChoices.expertise) ? oldChoices.expertise : [];
          const newChoices = isObj(staged.classChoices) && isObj(staged.classChoices.rogue)
            ? staged.classChoices.rogue as Obj : {};
          const nextExpertise = Array.isArray(newChoices.expertise) ? newChoices.expertise : [];
          const sameSkills = oldSkills.length !== 4 ||
            (oldSkills.length === nextSkills.length && oldSkills.every(skill => nextSkills.includes(skill)));
          const keptExpertise = oldExpertise.every(skill => nextExpertise.includes(skill));
          if (!sameSkills || !keptExpertise) {
            throw new SaveError(409, "ROGUE_CLASS_CHOICES_IMMUTABLE",
              "Düzenbazın önceki sınıf becerileri ve kazandığı Uzmanlık seçimleri sonradan değiştirilemez.");
          }
        }
      }

      const ack = String(staged.levelUpAcknowledgeLevel ?? "").trim();
      if (ack) {
        if (!/^\d{1,2}$/.test(ack)) throw new SaveError(422, "LEVEL_UP_ACK_INVALID", "Seviye onayı geçersiz.");
        const ackLevel = Number(ack);
        const pending = (Array.isArray(projection.pendingChoices) ? projection.pendingChoices : [])
          .filter((choice: unknown) => isObj(choice) &&
            Number(choice.characterLevel ?? choice.classLevel) === ackLevel);
        const blockers = customSubclass ? pending.filter((choice: Obj) => choice.type !== "subclass") : pending;
        if (blockers.length) {
          throw new SaveError(422, "LEVEL_UP_CHOICES_PENDING",
            "Bu seviye adımı onaylanmadan önce sınıf özellikleri ve ASI/hüner seçimleri tamamlanmalıdır.");
        }
      }

      // These values come only from persisted character inputs + the Kanguen
      // 1.44.0 / D&D 5e 2014 progression projection. Client-supplied HP is ignored.
      staged.hp = projection.hp;
      staged.maxHp = projection.maxHp;
      staged.hitDie = projection.hitDie;

      const envelope = progressionEnvelope(projection, customSubclass);
      const saved = await rpc(fetcher, url, serviceKey, "Bearer " + serviceKey,
        "gm_s02_save_character_progression_v1", {
          p_code: roomCode,
          p_invite: invite,
          p_user_id: userId,
          p_member_id: context.member_id,
          p_expected_character_digest: context.character_digest,
          p_character: staged,
          p_progression: envelope,
        });
      if (!isObj(saved) || saved.status !== "committed") {
        throw new SaveError(502, "CHARACTER_SAVE_NOT_CONFIRMED", "Sunucu karakter kaydını onaylamadı.");
      }
      return json(200, saved, origin);
    } catch (error) {
      if (error instanceof SaveError) {
        return json(error.status, { status: "rejected", error_code: error.code, message: error.message }, origin);
      }
      return json(500, {
        status: "rejected",
        error_code: "CHARACTER_SAVE_INTERNAL_ERROR",
        message: "Karakter kaydı sırasında beklenmeyen bir sunucu hatası oluştu.",
      }, origin);
    }
  };
}
