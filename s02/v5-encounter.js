(() => {
  "use strict";

  const CONFIG_KEY = "gm_masasi_config_v1";
  const SESSION_KEY = "gm_masasi_session_v1";
  const DEFAULT_CONFIG = {
    url: "https://bfngnzjgozrlpaavlhjk.supabase.co",
    key: "sb_publishable_5hTGXmJUzy0PEV8eA_LlSg_Ln2iOS1E",
  };
  const PANEL_ID = "v5EncounterPanel";
  const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

  function readJson(key, fallback) {
    try {
      const value = localStorage.getItem(key);
      return value ? JSON.parse(value) : fallback;
    } catch {
      return fallback;
    }
  }

  function getContext() {
    const config = { ...DEFAULT_CONFIG, ...(readJson(CONFIG_KEY, {}) || {}) };
    const session = readJson(SESSION_KEY, null);
    if (!config.url || !config.key || !session) return null;
    const isHost = session.isHost === true || Boolean(session.gmKey);
    const roomCode = String(session.code || "").trim().toUpperCase();
    const gmKey = String(session.gmKey || "").trim();
    if (!isHost || !roomCode || !gmKey) return null;
    return { config, session, roomCode, gmKey };
  }

  function authStorageKey(config) {
    try {
      const projectRef = new URL(config.url).hostname.split(".")[0];
      return "sb-" + projectRef + "-auth-token";
    } catch {
      return null;
    }
  }

  async function getAuthSession(config) {
    const key = authStorageKey(config);
    if (!key) throw new Error("Supabase proje adresi geçersiz.");
    let stored = readJson(key, null);
    if (stored?.currentSession) stored = stored.currentSession;
    if (!stored?.access_token) {
      throw new Error("Etkin Supabase oturumu bulunamadı. Mevcut GM hesabını yeniden doğrula.");
    }

    const expiresAt = Number(stored.expires_at || 0) * 1000;
    if (stored.refresh_token && expiresAt && expiresAt < Date.now() + 45_000) {
      const response = await fetch(config.url.replace(/\/+$/, "") + "/auth/v1/token?grant_type=refresh_token", {
        method: "POST",
        headers: {
          apikey: config.key,
          "Content-Type": "application/json",
          Accept: "application/json",
        },
        body: JSON.stringify({ refresh_token: stored.refresh_token }),
        cache: "no-store",
      });
      const refreshed = await response.json().catch(() => null);
      if (!response.ok || !refreshed?.access_token) {
        throw new Error("Supabase oturumu yenilenemedi. GM hesabını yeniden doğrula.");
      }
      stored = refreshed;
      localStorage.setItem(key, JSON.stringify(stored));
    }
    return stored;
  }

  function newOperation(roomCode) {
    const operationId = crypto.randomUUID();
    return {
      operation_id: operationId,
      request_id: crypto.randomUUID(),
      idempotency_key: "encounter:" + roomCode + ":" + operationId,
      created_at: new Date().toISOString(),
    };
  }

  function pendingKey(roomCode) {
    return "gm_masasi_v5_pending_encounter_v1:" + roomCode;
  }

  function showStatus(panel, message, kind = "info") {
    const node = panel.querySelector("[data-v5-status]");
    if (!node) return;
    node.textContent = message;
    node.dataset.kind = kind;
  }

  function describeResult(body) {
    const status = String(body?.status || "failure");
    const code = String(body?.error_code || body?.owner_result?.error_code || "");
    if (status === "committed" || status === "duplicate") {
      const encounterId = body?.receipt_id || body?.owner_result?.receipt?.encounter_id ||
        body?.owner_result?.receipt_id || "";
      return {
        terminal: true,
        kind: "success",
        text: "Karşılaşma kaydedildi. Durum: İnisiyatif kayıt aşamasında." +
          (encounterId ? " Karşılaşma kimliği: " + encounterId : ""),
      };
    }
    if (status === "pending" || status === "accepted") {
      return {
        terminal: false,
        kind: "pending",
        text: "İşlem beklemede. Aynı komut kimliğiyle yeniden kontrol edebilirsin; ikinci bir karşılaşma oluşturulmaz.",
      };
    }
    const messages = {
      V5_FEATURE_DISABLED: "V5 şu anda sunucu tarafında kapalı. Komut reddedildi; V4'e otomatik geçiş yapılmadı.",
      ANONYMOUS_USER_BLOCKED: "GM oturumu anonim. Yukarıdaki mevcut GM hesabı doğrulama bölümünü tamamla.",
      AUTH_REQUIRED: "Supabase kullanıcı oturumu bulunamadı. GM hesabını yeniden doğrula.",
      AUTH_INVALID: "Supabase oturumunun süresi dolmuş. GM hesabını yeniden doğrula.",
      PLAYER_ROSTER_LIMIT: "Karşılaşma için aynı odada 1–8 oyuncu bulunmalı.",
      ACTIVE_ENCOUNTER_EXISTS: "Bu odada zaten açık bir karşılaşma var.",
      NPC_SELECTION_SOURCE_NOT_READY: "NPC seçimi henüz yetkili sahne kaynağına bağlanmadı.",
      ATTESTATION_SIGNER_NOT_CONFIGURED: "Sunucu imzalayıcı anahtarı yapılandırılmamış.",
      ATTESTATION_KEY_NOT_ACTIVE: "Combat tarafındaki doğrulama anahtarı aktif değil.",
      ATTESTATION_KEY_MISMATCH: "Runtime private key ile Combat public key eşleşmiyor.",
      ORIGIN_NOT_ALLOWED: "Bu arayüz adresi Runtime CORS izin listesinde değil.",
      OWNER_HTTP_403: "Combat Owner imza doğrulamasını veya yetki kontrolünü reddetti.",
      OWNER_HTTP_503: "Combat Owner şu anda kullanılamıyor. İşlemi aynı kimlikle tekrar kontrol et.",
    };
    return {
      terminal: status === "conflict" || status === "rejected",
      kind: status === "conflict" || status === "rejected" ? "warning" : "error",
      text: (messages[code] || code || "V5 işlemi tamamlanamadı: " + status) +
        (body?.message ? " " + String(body.message) : ""),
    };
  }

  async function callRuntime(context, operation) {
    const auth = await getAuthSession(context.config);
    const body = {
      protocol: "GM_GAME_COMMAND_V1",
      action: "execute",
      request_id: operation.request_id,
      operation_id: operation.operation_id,
      idempotency_key: operation.idempotency_key,
      command_type: "encounter.create",
      expected_revisions: { combat: null },
      payload: { npc_ids: [] },
      room_auth: {
        room_code: context.roomCode,
        gm_key: context.gmKey,
      },
    };

    const response = await fetch(context.config.url.replace(/\/+$/, "") + "/functions/v1/gm-v5-runtime", {
      method: "POST",
      headers: {
        apikey: context.config.key,
        Authorization: "Bearer " + auth.access_token,
        "Content-Type": "application/json",
        Accept: "application/json",
      },
      body: JSON.stringify(body),
      cache: "no-store",
    });
    const result = await response.json().catch(() => null);
    if (!result || typeof result !== "object") {
      throw new Error("Runtime yanıtı okunamadı. Aynı işlem kimliği saklandı; tekrar kontrol edebilirsin.");
    }
    return result;
  }

  function createPanel() {
    const section = document.createElement("section");
    section.className = "panel";
    section.id = PANEL_ID;
    section.innerHTML = \`
      <h3 class="section-title">V5 · Karşılaşma</h3>
      <p class="section-intro">Odayı V5 Encounter motorunda aç. Sunucu GM kimliğini, oda yetkisini ve 1–8 kişilik oyuncu listesini doğrular.</p>
      <div class="notice" data-v5-status role="status" aria-live="polite">
        Bu ilk dilim yalnızca oyuncu roster'ını kaydeder. NPC seçimi, inisiyatif ve tur yönetimi henüz bu aşamaya dahil değildir.
      </div>
      <div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:12px">
        <button type="button" class="btn btn-gold" data-v5-create>Karşılaşmayı başlat</button>
      </div>
      <p class="hint" style="margin-top:9px">V5 kapalıysa komut reddedilir. V4'e sessiz geçiş yapılmaz. Aynı işlem tekrar gönderildiğinde idempotency koruması devrededir.</p>
    \`;
    return section;
  }

  function attachPanel() {
    const context = getContext();
    const identityPanel = document.getElementById("gmIdentityPanel");
    const existing = document.getElementById(PANEL_ID);
    if (!context || !identityPanel) {
      existing?.remove();
      return;
    }
    if (existing?.dataset.roomCode === context.roomCode) return;
    existing?.remove();

    const panel = createPanel();
    panel.dataset.roomCode = context.roomCode;
    identityPanel.insertAdjacentElement("afterend", panel);

    const createButton = panel.querySelector("[data-v5-create]");
    const readPending = (roomCode) => readJson(pendingKey(roomCode), null);
    const writePending = (roomCode, value) => localStorage.setItem(pendingKey(roomCode), JSON.stringify(value));
    const clearPending = (roomCode) => localStorage.removeItem(pendingKey(roomCode));

    const refreshButton = () => {
      const activeContext = getContext();
      if (!activeContext) {
        createButton.disabled = true;
        return;
      }
      const pending = readPending(activeContext.roomCode);
      createButton.textContent = pending ? "Aynı karşılaşma işlemini sürdür" : "Karşılaşmayı başlat";
    };

    const submit = async () => {
      createButton.disabled = true;
      try {
        const activeContext = getContext();
        if (!activeContext) throw new Error("Etkin GM oda oturumu bulunamadı.");
        if (activeContext.roomCode !== panel.dataset.roomCode) {
          attachPanel();
          throw new Error("Oda değişti. Yeni oda panelini kullan.");
        }
        let operation = readPending(activeContext.roomCode);
        if (!operation) {
          operation = newOperation(activeContext.roomCode);
          writePending(activeContext.roomCode, operation);
        }
        showStatus(panel, "GM hesabı ve oda yetkisi sunucuda doğrulanıyor; karşılaşma kaydediliyor…");
        const body = await callRuntime(activeContext, operation);
        const outcome = describeResult(body);
        showStatus(panel, outcome.text, outcome.kind);
        if (outcome.terminal) clearPending(activeContext.roomCode);
      } catch (error) {
        showStatus(panel, String(error?.message || error), "error");
      } finally {
        refreshButton();
        createButton.disabled = false;
      }
    };

    createButton.addEventListener("click", submit);
    refreshButton();
    if (readPending(context.roomCode)) {
      showStatus(panel, "Önceki karşılaşma işlemi terminal sonuca ulaşmamış. Aynı işlem kimliğiyle güvenli kontrol yapılabilir.", "pending");
    }
  }

  function boot() {
    attachPanel();
    const app = document.getElementById("app");
    if (app) {
      const observer = new MutationObserver(() => attachPanel());
      observer.observe(app, { childList: true, subtree: true });
    }
    window.setInterval(attachPanel, 1000);
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", boot, { once: true });
  } else {
    boot();
  }
})();
