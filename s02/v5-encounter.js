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

  async function getAuthSession() {
    const client = window.__GM_MASASI_SUPABASE__;
    if (!client?.auth?.getSession) {
      throw new Error("Ana GM Masası Supabase oturumu henüz hazır değil. Sayfayı yenile ve GM hesabını doğrula.");
    }
    const current = await client.auth.getSession();
    if (current.error) throw current.error;
    let session = current.data?.session || null;
    if (!session) throw new Error("Etkin Supabase oturumu bulunamadı. Mevcut GM hesabını yeniden doğrula.");

    const expiresAt = Number(session.expires_at || 0);
    if (expiresAt && expiresAt < Date.now() / 1000 + 45 && client.auth.refreshSession) {
      const refreshed = await client.auth.refreshSession();
      if (refreshed.error || !refreshed.data?.session) {
        throw new Error("Supabase oturumu yenilenemedi. GM hesabını yeniden doğrula.");
      }
      session = refreshed.data.session;
    }
    if (!session.access_token) throw new Error("Supabase erişim anahtarı bulunamadı.");
    return session;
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

  function npcInitiativePendingKey(roomCode) {
    return "gm_masasi_v5_pending_npc_initiative_v1:" + roomCode;
  }

  function escapeHtml(value) {
    return String(value ?? "").replace(/[&<>"']/g, (char) => ({
      "&":"&amp;","<":"&lt;",">":"&gt;","\"":"&quot;","'":"&#39;",
    })[char]);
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
      const initiativeState = body?.initiative_status?.initiative_state ||
        body?.owner_result?.initiative_status?.initiative_state;
      const encounterId = body?.encounter?.encounter_id || body?.owner_result?.receipt?.encounter_id ||
        body?.receipt_id || "";
      return {
        terminal: true,
        kind: "success",
        text: initiativeState
          ? "S-02 oyuncu ve NPC zarları doğrulandı. Birleşik inisiyatif sırası atomik kaydedildi; savaş başladı." +
            (encounterId ? " Karşılaşma: " + encounterId : "")
          : "Karşılaşma kaydedildi. Oyuncu ve NPC inisiyatifleri bekleniyor." +
            (encounterId ? " Karşılaşma kimliği: " + encounterId : ""),
      };
    }
    if (status === "awaiting_tiebreak") {
      return {
        terminal: false,
        kind: "pending",
        text: "İnisiyatif zarları tamamlandı ancak aynı toplam ve Çeviklik değerinde beraberlik var. Sıra, D&D 5e 2014 beraberlik kuralı çözülmeden kaydedilmedi.",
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
      ACTIVE_SCENE_NPC_ID_INVALID: "Aktif sahnedeki NPC kimliği doğrulanamadı; karşılaşma açılmadı.",
      ACTIVE_SCENE_NPC_ID_MISSING: "Aktif NPC kaydında doğrulanabilir kimlik yok; karşılaşma açılmadı.",
      ACTIVE_SCENE_NPC_LIMIT: "Aktif sahnedeki NPC sayısı V5 sınırını aşıyor.",
      CLIENT_NPC_SELECTION_NOT_ALLOWED: "NPC listesi istemciden kabul edilmez; sunucu GM sahne belleğini kullanır.",
      ATTESTATION_SIGNER_NOT_CONFIGURED: "Sunucu imzalayıcı anahtarı yapılandırılmamış.",
      ATTESTATION_KEY_NOT_ACTIVE: "Combat tarafındaki doğrulama anahtarı aktif değil.",
      ATTESTATION_KEY_MISMATCH: "Runtime private key ile Combat public key eşleşmiyor.",
      ORIGIN_NOT_ALLOWED: "Bu arayüz adresi Runtime CORS izin listesinde değil.",
      OWNER_HTTP_403: "Combat Owner imza doğrulamasını veya yetki kontrolünü reddetti.",
      OWNER_HTTP_503: "Combat Owner şu anda kullanılamıyor. İşlemi aynı kimlikle tekrar kontrol et.",
      NPC_PROFILE_A16_16_VALIDATION_FAILED: "NPC savaş profili A16.16 doğrulamasından geçmedi. Eksik veya geçersiz savaş değerlerini kontrol et.",
      INITIATIVE_NPC_PROFILE_ROSTER_MISMATCH: "Her aktif sahne NPC'si için tam bir GM onaylı savaş profili gerekli.",
      S02_NPC_INITIATIVE_ROLL_FAILED: "S-02 NPC inisiyatif zarı reddedildi; yeni zar uydurulmadı.",
      S02_PLAYER_INITIATIVE_RECEIPTS_INCOMPLETE: "Oyuncu inisiyatif zarları henüz tamamlanmadı.",
    };
    return {
      terminal: status === "conflict" || status === "rejected",
      kind: status === "conflict" || status === "rejected" ? "warning" : "error",
      text: (messages[code] || code || "V5 işlemi tamamlanamadı: " + status) +
        (body?.message ? " " + String(body.message) : ""),
    };
  }

  async function callRuntime(context, operation, action = "execute") {
    const auth = await getAuthSession();
    const body = {
      protocol: "GM_GAME_COMMAND_V1",
      action,
      request_id: operation.request_id,
      operation_id: operation.operation_id,
      room_auth: {
        room_code: context.roomCode,
        gm_key: context.gmKey,
      },
    };
    if (action === "execute") {
      body.idempotency_key = operation.idempotency_key;
      body.command_type = "encounter.create";
      body.expected_revisions = { combat: null };
      body.payload = { npc_ids: [] };
    } else if (action === "resolve_initiative") {
      body.idempotency_key = operation.idempotency_key;
      body.payload = { npc_profiles: operation.npc_profiles || [] };
    }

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
    section.innerHTML = `
      <h3 class="section-title">V5 · Karşılaşma</h3>
      <p class="section-intro">Odayı V5 Encounter motorunda aç. Sunucu GM kimliğini, oda yetkisini ve 1–8 kişilik oyuncu listesini doğrular.</p>
      <div class="notice" data-v5-status role="status" aria-live="polite">
        Oyuncular oda üyelerinden alınır. NPC'ler yalnızca GM'nin doğruladığı aktif sahne NPC listesinden karşılaşmaya katılır; odadaki diğer NPC'ler otomatik eklenmez. NPC inisiyatifi ayrıca GM kararı bekler.
      </div>
      <div class="notice" data-v5-encounter hidden style="margin-top:10px">
        <strong data-v5-encounter-title></strong>
        <p data-v5-encounter-roster style="margin:5px 0 0"></p>
        <p data-v5-initiative style="margin:8px 0 0;white-space:pre-line"></p>
        <div data-v5-npc-editor hidden style="margin-top:12px"></div>
        <button type="button" class="btn btn-gold" data-v5-resolve-initiative hidden style="margin-top:10px">
          GM onayıyla NPC zarlarını at ve birleşik sırayı kaydet
        </button>
      </div>
      <div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:12px">
        <button type="button" class="btn btn-gold" data-v5-create>Karşılaşmayı başlat</button>
        <button type="button" class="btn btn-ghost" data-v5-refresh>Aktif karşılaşmayı yenile</button>
      </div>
      <p class="hint" style="margin-top:9px">V5 kapalıysa komut reddedilir. V4'e sessiz geçiş yapılmaz. Aynı işlem tekrar gönderildiğinde idempotency koruması devrededir.</p>
    `;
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
    const refreshButtonElement = panel.querySelector("[data-v5-refresh]");
    const encounterCard = panel.querySelector("[data-v5-encounter]");
    const encounterTitle = panel.querySelector("[data-v5-encounter-title]");
    const encounterRoster = panel.querySelector("[data-v5-encounter-roster]");
    const encounterInitiative = panel.querySelector("[data-v5-initiative]");
    const npcEditor = panel.querySelector("[data-v5-npc-editor]");
    const resolveInitiativeButton = panel.querySelector("[data-v5-resolve-initiative]");
    let hasActiveEncounter = false;
    const readPending = (roomCode) => readJson(pendingKey(roomCode), null);
    const writePending = (roomCode, value) => localStorage.setItem(pendingKey(roomCode), JSON.stringify(value));
    const clearPending = (roomCode) => localStorage.removeItem(pendingKey(roomCode));

    const refreshButton = () => {
      const activeContext = getContext();
      if (!activeContext) {
        createButton.disabled = true;
        refreshButtonElement.disabled = true;
        return;
      }
      const pending = readPending(activeContext.roomCode);
      createButton.disabled = hasActiveEncounter;
      createButton.textContent = hasActiveEncounter
        ? "Bu odada açık karşılaşma var"
        : pending ? "Aynı karşılaşma işlemini sürdür" : "Karşılaşmayı başlat";
      refreshButtonElement.disabled = false;
    };

    const renderEncounter = (encounter, receipt = null, initiativeStatus = null) => {
      const source = encounter || receipt || null;
      const roster = source?.roster_snapshot || source?.roster || null;
      const players = Array.isArray(roster?.players) ? roster.players : [];
      const npcs = Array.isArray(roster?.npcs) ? roster.npcs : [];
      const encounterId = source?.encounter_id || source?.id || "";
      const status = source?.status || "collecting_initiative";
      if (!source) {
        hasActiveEncounter = false;
        encounterCard.hidden = true;
        createButton.disabled = false;
        encounterInitiative.textContent = "";
        return;
      }
      hasActiveEncounter = true;
      encounterCard.hidden = false;
      encounterTitle.textContent = "Aktif karşılaşma · " + (encounterId || "kimlik bilgisi yok");
      encounterRoster.textContent = "Durum: " +
        (status === "collecting_initiative" ? "İnisiyatif kayıt aşamasında" : status) +
        " · Oyuncular: " + (players.length
          ? players.map((player) => String(player.display_name || player.name || player.actor_id || "Oyuncu")).join(", ")
          : "Roster bilgisi bulunamadı") +
        " · NPC'ler: " + (npcs.length
          ? npcs.map((npc) => String(npc.display_name || npc.name || npc.actor_id || "NPC")).join(", ")
          : "yok");

      const playerName = (memberId) => {
        const player = players.find((entry) => String(entry.actor_id || entry.id || "") === String(memberId));
        return player
          ? String(player.display_name || player.name || player.actor_id || "Oyuncu")
          : "Bilinmeyen oyuncu";
      };
      const actorName = (entry) => {
        const id = String(entry.actor_id || entry.member_id || "");
        if (entry.actor_type === "npc" || id.startsWith("npc:")) {
          const npc = npcs.find((item) => String(item.actor_id || "") === id);
          return String(npc?.display_name || npc?.name || entry.display_name || id || "NPC");
        }
        const known = playerName(id);
        return known === "Bilinmeyen oyuncu" ? String(entry.display_name || id || "Oyuncu") : known;
      };
      const npcGateText = (initiativeValue) => {
        const gate = initiativeValue?.npc_initiative_status;
        if (gate?.status !== "awaiting_gm_initiative") return "";
        const names = Array.isArray(gate.pending_display_names) ? gate.pending_display_names : [];
        return "\nGM kontrollü NPC inisiyatifi bekleniyor: " + names.join(", ") +
          ". Oyuncu S-02 zarları NPC inisiyatifinin yerine geçmez.";
      };
      const initiative = initiativeStatus || source.initiative_status || null;
      const committedState = initiative?.initiative_state || source?.initiative_state ||
        (source?.initiative_state?.status === "active" ? source.initiative_state : null);
      const isCommitted = initiative?.resolution_status === "active" || committedState?.status === "active";
      const waitingForTie = initiative?.resolution_status === "awaiting_tiebreak";
      if (status === "collecting_initiative" && !isCommitted && !waitingForTie) {
        npcEditor.hidden = npcs.length === 0;
        const numberField = (key,label,min,max) =>
          `<label style="display:block;font-size:12px;color:#d8d1c3">${label}
            <input type="number" data-field="${key}" min="${min}" max="${max}" step="1" required
              style="display:block;width:100%;min-width:0;margin-top:4px"></label>`;
        npcEditor.innerHTML = npcs.map((npc) => {
          const id = String(npc.actor_id || "");
          const name = String(npc.display_name || npc.name || id);
          return `
            <section data-v5-npc-profile-row data-npc-id="${escapeHtml(id)}"
              style="border:1px solid #66533a;border-radius:10px;padding:10px;margin:8px 0">
              <strong>${escapeHtml(name)}</strong>
              <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:8px">
                <label style="font-size:12px">Savaşçı türü
                  <select data-field="entityKind" style="display:block;width:100%;margin-top:4px">
                    <option value="npc">NPC</option><option value="monster">Canavar</option><option value="summon">Çağrılmış varlık</option>
                  </select>
                </label>
                ${numberField("armorClass","Zırh Sınıfı",0,40)}
                ${numberField("hpCurrent","Mevcut Can",0,99999)}
                ${numberField("hpMaximum","Maksimum Can",1,99999)}
                ${numberField("speedWalk","Yürüme hızı (ft.)",0,1000)}
              </div>
              <p style="font-size:12px;margin:10px 0 6px;color:#d8d1c3">Yetenek değerleri</p>
              <div style="display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px">
                ${numberField("str","Güç",1,30)}
                ${numberField("dex","Çeviklik",1,30)}
                ${numberField("con","Dayanıklılık",1,30)}
                ${numberField("int","Zekâ",1,30)}
                ${numberField("wis","Bilgelik",1,30)}
                ${numberField("cha","Karizma",1,30)}
              </div>
            </section>`;
        }).join("");
        resolveInitiativeButton.hidden = false;
        resolveInitiativeButton.textContent = npcs.length
          ? "GM onayıyla NPC zarlarını at ve birleşik sırayı kaydet"
          : "S-02 makbuzlarını doğrula ve savaşı başlat";
      } else {
        npcEditor.hidden = true;
        resolveInitiativeButton.hidden = true;
        npcEditor.innerHTML = "";
      }
      if (!initiative) {
        encounterInitiative.textContent = "İnisiyatif makbuzları henüz okunmadı. Sunucudan yenileyebilirsin.";
      } else if (initiative.status === "unavailable") {
        encounterInitiative.textContent = "İnisiyatif doğrulaması kullanılamıyor: S-02 makbuz okuma servisi kurulu değil veya erişilemiyor. İstemci zar sonuçları kullanılmaz.";
      } else if (initiative.status === "not_ready") {
        encounterInitiative.textContent = "GM inisiyatif isteği henüz bu turun geçerli anlatı mesajına bağlanmadı.";
      } else if (initiative.status === "no_request") {
        encounterInitiative.textContent = "Bu karşılaşma için GM tarafından henüz inisiyatif zarı istenmedi.";
      } else if (initiative.status === "rejected") {
        encounterInitiative.textContent = "S-02 inisiyatif makbuzları reddedildi: " +
          String(initiative.error_code || "doğrulama hatası") + ". Sıralama oluşturulmadı.";
      } else if (initiative.status === "pending" || initiative.status === "ready") {
        const results = Array.isArray(initiative.results) ? initiative.results : [];
        const expected = Number(initiative.expected_count || 0);
        const received = Number(initiative.received_count || results.length);
        const preview = Array.isArray(initiative.order_preview) ? initiative.order_preview : results;
        const lines = preview.map((entry,index) =>
          (Number.isInteger(Number(entry.rank)) ? Number(entry.rank) + ". " : (index+1) + ". ") +
          actorName(entry) + ": " + Number(entry.initiative_total) +
          " (d20 " + Number(entry.natural) +
          ", DEX " + (Number(entry.dex_modifier) >= 0 ? "+" : "") +
          Number(entry.dex_modifier) + ", skor " + Number(entry.dex_score) + ")"
        );
        const missing = Array.isArray(initiative.missing_member_ids) ? initiative.missing_member_ids : [];
        if (initiative.status === "ready") {
          if (initiative.resolution_status === "active" || initiative.initiative_state?.status === "active") {
            encounterInitiative.textContent = "S-02 oyuncu makbuzları ve GM onaylı NPC makbuzları doğrulandı. Birleşik sıra atomik olarak kaydedildi; savaş başladı.\\n" +
              lines.join("\\n");
            resolveInitiativeButton.hidden = true;
            npcEditor.hidden = true;
          } else if (initiative.resolution_status === "awaiting_tiebreak") {
            const ties = Array.isArray(initiative.unresolved_ties) ? initiative.unresolved_ties : [];
            encounterInitiative.textContent = "İnisiyatif zarları tamamlandı ancak beraberlik çözülmeli. Sıra kaydedilmedi.\\n" +
              lines.join("\\n") + (ties.length ? "\\nBeraberlik: " + ties.map(group =>
                group.entries.map(entry => actorName(entry)).join(" / ") +
                " (toplam " + group.initiative_total + ", DEX " + group.dex_score + ")"
              ).join("; ") : "");
            resolveInitiativeButton.hidden = true;
          } else {
            const ties = Array.isArray(initiative.tie_groups) ? initiative.tie_groups : [];
            const tieText = ties.map((group) =>
              "Beraberlik · " + group.display_names.join(" / ") +
              " (toplam " + Number(group.initiative_total) +
              ", DEX " + Number(group.dex_score) + ")"
            );
            const playerResolution = initiative.player_resolution_status || initiative.resolution_status;
            const resolutionText = playerResolution === "players_choose_order"
              ? "\\nEşit oyuncular kendi aralarında sıra belirlemeli."
              : "\\nOyuncu inisiyatifi hazır; GM onayı bekleniyor.";
            encounterInitiative.textContent = "S-02 makbuzları doğrulandı · " + received + "/" + expected +
              " oyuncu\\n" + lines.join("\\n") +
              (tieText.length ? "\\n" + tieText.join("\\n") : "") +
              resolutionText + npcGateText(initiative) +
              "\\nBirleşik sıra henüz Combat tur sırasına yazılmadı.";
          }
        } else {
          encounterInitiative.textContent = "İnisiyatif zarları bekleniyor · " + received + "/" + expected +
            " oyuncu\n" + lines.join("\n") +
            (missing.length ? "\nBeklenen: " + missing.map(playerName).join(", ") : "") +
            npcGateText(initiative) +
            "\nOyuncu makbuzları ve GM kontrollü NPC inisiyatifi tamamlanmadan birleşik sıra oluşturulmaz.";
        }
      } else {
        encounterInitiative.textContent = "S-02 inisiyatif durumu: " + String(initiative.status);
      }
      createButton.disabled = true;
      createButton.textContent = "Bu odada açık karşılaşma var";
    };

    const refreshActive = async () => {
      refreshButtonElement.disabled = true;
      try {
        const activeContext = getContext();
        if (!activeContext || activeContext.roomCode !== panel.dataset.roomCode) {
          throw new Error("Etkin GM oda oturumu bulunamadı.");
        }
        showStatus(panel,"Sunucudaki aktif karşılaşma kontrol ediliyor…");
        const queryOperation = {
          operation_id: crypto.randomUUID(),
          request_id: crypto.randomUUID(),
        };
        const body = await callRuntime(activeContext,queryOperation,"query_active_encounter");
        const owner = body.owner_result || {};
        if (body.status === "found" || owner.status === "found") {
          renderEncounter(body.encounter || owner.encounter,null,owner.initiative_status);
          clearPending(activeContext.roomCode);
          showStatus(panel,"Bu oda için kayıtlı aktif karşılaşma bulundu.","success");
        } else if (body.status === "not_found" || owner.status === "not_found") {
          renderEncounter(null);
          showStatus(panel,"Bu odada aktif karşılaşma yok. Yeni bir karşılaşma başlatabilirsin.","info");
        } else {
          showStatus(panel,describeResult(body).text,describeResult(body).kind);
        }
      } catch (error) {
        showStatus(panel,String(error?.message || error),"error");
      } finally {
        refreshButtonElement.disabled = false;
        refreshButton();
      }
    };

    const submitNpcInitiative = async () => {
      resolveInitiativeButton.disabled = true;
      try {
        const activeContext = getContext();
        if (!activeContext || activeContext.roomCode !== panel.dataset.roomCode) {
          throw new Error("Etkin GM oda oturumu bulunamadı veya oda değişti.");
        }

        let operation = readJson(npcInitiativePendingKey(activeContext.roomCode), null);
        if (!operation) {
          const rows = [...npcEditor.querySelectorAll("[data-v5-npc-profile-row]")];
          const npcProfiles = rows.map((row) => {
            const read = (field) => row.querySelector(`[data-field="${field}"]`);
            const integer = (field, label, min, max) => {
              const input = read(field);
              const value = Number(input?.value);
              if (!input || input.value.trim() === "" || !Number.isInteger(value) || value < min || value > max) {
                throw new Error(`${row.dataset.npcId} için ${label} ${min}–${max} arasında tam sayı olmalı.`);
              }
              return value;
            };
            const armorClass = integer("armorClass","Zırh Sınıfı",0,40);
            const hpCurrent = integer("hpCurrent","Mevcut Can",0,99999);
            const hpMaximum = integer("hpMaximum","Maksimum Can",1,99999);
            if (hpCurrent > hpMaximum) {
              throw new Error(`${row.dataset.npcId} için Mevcut Can, Maksimum Can değerini aşamaz.`);
            }
            const speedWalk = integer("speedWalk","Yürüme hızı",0,1000);
            const abilityScores = {
              str:integer("str","Güç",1,30),
              dex:integer("dex","Çeviklik",1,30),
              con:integer("con","Dayanıklılık",1,30),
              int:integer("int","Zekâ",1,30),
              wis:integer("wis","Bilgelik",1,30),
              cha:integer("cha","Karizma",1,30),
            };
            const entityKind = read("entityKind")?.value;
            if (!["npc","monster","summon"].includes(entityKind)) {
              throw new Error(`${row.dataset.npcId} için savaşçı türü seçilmedi.`);
            }
            const rosterEntry = npcs.find((item) => item.actor_id === row.dataset.npcId);
            const name = String(rosterEntry?.display_name || rosterEntry?.name || row.dataset.npcId);
            return {
              actorId:row.dataset.npcId,
              name,
              entityKind,
              statBlock:{
                armorClass,
                hitPoints:{current:hpCurrent,maximum:hpMaximum,temporary:0},
                abilityScores,
                savingThrowBonuses:{},
                speed:{walk:speedWalk},
              },
            };
          });

          if (npcs.length && npcProfiles.length !== npcs.length) {
            throw new Error("Aktif sahnedeki her NPC için ayrı savaş profili gerekli.");
          }
          const next = newOperation(activeContext.roomCode);
          operation = {
            ...next,
            idempotency_key:"initiative:" + activeContext.roomCode + ":" + next.operation_id,
            npc_profiles:npcProfiles,
          };
          localStorage.setItem(npcInitiativePendingKey(activeContext.roomCode),JSON.stringify(operation));
        }

        showStatus(panel,"GM onaylı profiller A16.16 ile doğrulanıyor; S-02 NPC zarları ve oyuncu makbuzları birleştiriliyor…");
        const body = await callRuntime(activeContext,operation,"resolve_initiative");
        const outcome = describeResult(body);
        showStatus(panel,outcome.text,outcome.kind);
        if (body.status === "committed" || body.status === "duplicate") {
          localStorage.removeItem(npcInitiativePendingKey(activeContext.roomCode));
          const owner = body.owner_result || {};
          renderEncounter(body.encounter || owner.encounter || null,null,
            body.initiative_status || owner.initiative_status || null);
          await refreshActive();
        } else if (body.status === "awaiting_tiebreak") {
          showStatus(panel,"Zarlar doğrulandı fakat 5e beraberliği var. Sıra kaydedilmedi; yeniden zar atılmadı.", "warning");
        } else if (outcome.terminal) {
          localStorage.removeItem(npcInitiativePendingKey(activeContext.roomCode));
        }
      } catch (error) {
        showStatus(panel,String(error?.message || error),"error");
      } finally {
        resolveInitiativeButton.disabled = false;
        refreshButton();
      }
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
        if (body.status === "committed" || body.status === "duplicate") {
          const owner = body.owner_result || {};
          renderEncounter(null,owner.receipt || null);
        }
        if (outcome.terminal) clearPending(activeContext.roomCode);
      } catch (error) {
        showStatus(panel, String(error?.message || error), "error");
      } finally {
        refreshButton();
      }
    };

    createButton.addEventListener("click", submit);
    resolveInitiativeButton.addEventListener("click",submitNpcInitiative);
    refreshButtonElement.addEventListener("click",refreshActive);
    refreshButton();
    if (readPending(context.roomCode)) {
      showStatus(panel, "Önceki karşılaşma işlemi terminal sonuca ulaşmamış. Aynı işlem kimliğiyle güvenli kontrol yapılabilir.", "pending");
    }
    void refreshActive();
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
