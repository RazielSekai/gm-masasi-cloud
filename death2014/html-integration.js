  // Death 2014 integration. This block runs inside the S-02 application scope.
  // All dice and state changes are resolved by the server.
  (() => {
    let panel, pending = null, pendingDeathDecision = null, lastTurn = '', lastSession = '', busy = false, lastV5PollAt = 0;
    const el = id => panel.querySelector('#death14-' + id);
    const show = value => { el('output').textContent = typeof value === 'string' ? value : JSON.stringify(value, null, 2); };
    const call = (name, args = {}) => s02Call(name, { p_code: session.code, ...args });
    const uuid = () => {
      if (!globalThis.crypto?.randomUUID) throw new Error('Güvenli bağlantı gerekli.');
      return crypto.randomUUID();
    };
    async function run(fn) {
      if (busy) return;
      busy = true;
      try { await fn(); } catch (e) { show(e.message || String(e)); } finally { busy = false; }
    }
    const member = () => el('member').value;
    const gm = () => {
      if (!session?.gmKey) throw new Error('GM oturumu gerekli.');
      return session.gmKey;
    };
    async function sendPending() {
      if (!pending) throw new Error('Bekleyen istek yok.');
      if (pending.code !== session?.code) throw new Error('Bekleyen istek farklı bir odaya ait.');
      const result = await call('death2014_gm_event', pending.args);
      pending = null;
      show(result);
      await loadSnapshot(true);
    }
    async function decideIndomitableDeathSave(useIndomitable) {
      if (!pendingDeathDecision) throw new Error('Bekleyen Yılmaz ölüm kurtarışı bulunamadı.');
      const pendingDecision = pendingDeathDecision;
      const result = await call('death2014_indomitable_decide', {
        p_turn: pendingDecision.turn_id,
        p_request_id: uuid(),
        p_use_indomitable: useIndomitable
      });
      if (result?.error_code) {
        show(result);
        return;
      }
      pendingDeathDecision = null;
      el('indomitable-choice').hidden = true;
      lastTurn = 'v5:' + pendingDecision.turn_id;
      show({
        message: useIndomitable
          ? 'Yılmaz kullanıldı; ölüm kurtarışı yeniden atıldı.'
          : 'İlk başarısız ölüm kurtarışı kabul edildi.',
        result
      });
      panel.open = true;
      await loadSnapshot(true);
    }
    async function event(kind) {
      if (pending) throw new Error('Önce bekleyen isteği yeniden gönderin veya sonucu kontrol ederek bırakın.');
      const key = gm(), target = member();
      if (!target) throw new Error('Oyuncu seçin.');
      const current = await call('death2014_gm_status', { p_gm_key: key, p_member: target });
      const amount = ['damage', 'heal'].includes(kind) ? Number(el('amount').value) : null;
      if (amount !== null && (!Number.isSafeInteger(amount) || amount < 0 || amount > 999999)) throw new Error('Miktar geçersiz.');
      const receipt = kind === 'medicine' ? el('receipt').value.trim() : null;
      if (kind === 'medicine' && !receipt) throw new Error('Tıp makbuzu gerekli.');
      pending = { code: session.code, args: { p_gm_key: key, p_member: target, p_event: uuid(),
        p_revision: current.revision, p_kind: kind, p_amount: amount, p_critical: el('critical').checked,
        p_receipt: receipt } };
      await sendPending();
    }
    function mount() {
      if (!document.body) return;
      if (!session?.code || !session?.memberId) { if (panel) panel.hidden = true; return; }
      if (!panel) {
        panel = document.createElement('details');
        panel.style.cssText = 'position:fixed;left:12px;bottom:12px;z-index:99998;background:#202127;color:white;border:1px solid #777;border-radius:8px;padding:10px;width:min(350px,90vw);max-height:70vh;overflow:auto;font:14px system-ui';
        panel.innerHTML = '<summary>Ölüm kurtulmaları · 2014</summary><small style="display:block;color:#c9b58e;padding:4px 2px 8px">V5 karşılaşmasında 0 Cana düşüş, bilinçsizlik ve tur başındaki ölüm kurtarması otomatik yönetilir.</small>' +
          '<div id="death14-indomitable-choice" hidden style="display:grid;gap:7px;padding:9px;margin:5px 0;border:1px solid #a98548;border-radius:9px;background:#2c251b">' +
          '<strong style="color:#f3d39a">Başarısız ölüm kurtarışı · Yılmaz kararı</strong>' +
          '<small style="color:#e2d5bc">İlk başarısız zar henüz ölüm kurtarışı sayacına işlenmedi. Yılmaz ile yeniden atabilir veya ilk sonucu kabul edebilirsin.</small>' +
          '<button id="death14-indomitable-reroll">Yılmaz ile yeniden at</button>' +
          '<button id="death14-indomitable-accept">İlk başarısızlığı kabul et</button></div>' +
          '<div style="display:grid;gap:6px;padding-top:8px">' +
          '<button id="death14-status">Kendi durumumu göster</button>' +
          '<div id="death14-gm"><div style="display:grid;gap:5px">' +
          '<label>Oyuncu <select id="death14-member"></select></label>' +
          '<button id="death14-enroll">Sistemi bu oyuncuda etkinleştir</button>' +
          '<button id="death14-gmstatus">Oyuncunun durumunu göster</button>' +
          '<label>Çözümlenmiş hasar / iyileştirme <input id="death14-amount" type="number" min="0" max="999999" value="1"></label>' +
          '<label><input id="death14-critical" type="checkbox"> Kritik hasar</label>' +
          '<button id="death14-damage">Hasarı uygula</button><button id="death14-heal">İyileştir</button>' +
          '<button id="death14-stabilize">Dengele</button>' +
          '<label>Makbuz <input id="death14-receipt"></label><button id="death14-medicine">Tıp sonucunu uygula</button>' +
          '<label>Şifacı üye kimliği <input id="death14-healer"></label><button id="death14-authorize">Tıp kontrolüne izin ver</button>' +
          '<button id="death14-retry">Bekleyen isteği yeniden gönder</button><button id="death14-discard">Sonucu kontrol ettim, bekleyen isteği bırak</button>' +
          '</div></div>' +
          '<label>Şifacı için hedef kimliği <input id="death14-target"></label>' +
          '<label>GM Tıp izni <input id="death14-permit"></label><button id="death14-roll">Tıp kontrolünü yap</button>' +
          '<pre id="death14-output" style="white-space:pre-wrap;overflow-wrap:anywhere"></pre></div>';
        document.body.appendChild(panel);
        const bind = (id, fn) => { el(id).onclick = () => run(fn); };
        bind('status', async () => show(await call('death2014_status')));
        bind('indomitable-reroll', () => decideIndomitableDeathSave(true));
        bind('indomitable-accept', () => decideIndomitableDeathSave(false));
        bind('enroll', async () => { show(await call('death2014_enroll', { p_gm_key: gm(), p_member: member() })); await loadSnapshot(true); });
        bind('gmstatus', async () => show(await call('death2014_gm_status', { p_gm_key: gm(), p_member: member() })));
        for (const kind of ['damage', 'heal', 'stabilize', 'medicine']) bind(kind, () => event(kind));
        bind('retry', sendPending);
        bind('discard', async () => { if (pending && !confirm('İşlem sunucuda uygulanmış olabilir. Durumu kontrol ettiniz mi?')) return; pending = null; show('Bekleyen istek bırakıldı.'); });
        bind('authorize', async () => {
          const target = member(), healer = el('healer').value.trim();
          if (!target || !healer) throw new Error('Hedef ve şifacı gerekli.');
          show(await call('s02_authorize', { p_gm_key: gm(), p_member: healer, p_action: uuid(),
            p_content: 'death2014:medicine:' + target, p_ability: 'wis', p_skill: 'medicine', p_mode: 'normal' }));
        });
        bind('roll', async () => {
          const target = el('target').value.trim(), permit = el('permit').value.trim();
          if (!target || !permit) throw new Error('Hedef ve izin gerekli.');
          show(await call('s02_roll_v2', { p_permit: permit, p_content: 'death2014:medicine:' + target }));
        });
      }
      panel.hidden = false;
      el('gm').hidden = !session.gmKey;
      if (lastSession !== session.code) {
        lastSession = session.code;
        lastTurn = '';
        pendingDeathDecision = null;
        el('indomitable-choice').hidden = true;
      }
      if (session.gmKey) {
        const select = el('member'), selected = select.value;
        const players = (snapshot?.players || []).filter(p => p.role === 'player');
        const signature = JSON.stringify(players.map(p => [p.id, p.display_name]));
        if (select.dataset.signature !== signature) {
          select.replaceChildren(...players.map(p => new Option(p.character?.name || p.display_name || p.id, p.id)));
          if (players.some(p => p.id === selected)) select.value = selected;
          select.dataset.signature = signature;
        }
      }
      const combat = getPublicRoomState().combat;
      if (pendingDeathDecision && (!combat?.active
          || String(combat.turnId) !== pendingDeathDecision.turn_id)) {
        pendingDeathDecision = null;
        el('indomitable-choice').hidden = true;
      }
      const turn = combat?.active && String(combat.currentActorId) === String(session.memberId) ? combat.turnId : '';
      if (turn && turn !== lastTurn && !busy) {
        lastTurn = turn;
        run(async () => {
          try {
            const state = await call('death2014_status');
            if (!state) return;
            const result = await call('death2014_turn_result', { p_turn: String(turn) });
            if (result) { show(result); panel.open = true; await loadSnapshot(true); }
          } catch (e) { lastTurn = ''; throw e; }
        });
      }
      if (!session.gmKey && Date.now()-lastV5PollAt>=4000 && !busy) {
        lastV5PollAt=Date.now();
        run(async () => {
          const response=await call('death2014_v5_current_turn_result');
          if(response?.status==='resolved' && response.result && response.turn_id) {
            const turnId=String(response.turn_id);
            const key='v5:'+turnId;
            const result=response.result;
            if(result.status==='reroll_available'
               && result.fighter_indomitable_reroll_available===true) {
              if(!pendingDeathDecision || pendingDeathDecision.turn_id!==turnId) {
                pendingDeathDecision={
                  turn_id:turnId,
                  original_die:Number(result.original_die??result.die),
                  uses_remaining:Number(result.fighter_indomitable_uses_remaining??0)
                };
                lastTurn=key;
                show({
                  message:'Başarısız ölüm kurtarışın bekliyor. Yılmaz kullanımını harcamadan önce kararını ver.',
                  original_die:pendingDeathDecision.original_die,
                  uses_remaining:pendingDeathDecision.uses_remaining
                });
              }
              el('indomitable-choice').hidden=false;
              panel.open=true;
            } else if(lastTurn!==key) {
              lastTurn=key;
              pendingDeathDecision=null;
              el('indomitable-choice').hidden=true;
              const state=result.status==='dead'?'Karakter öldü.':
                result.status==='stable'?'Karakter dengelendi.':
                result.status==='active'?'Karakter 1 Can ile bilincini kazandı.':
                'Ölüm kurtarışı tamamlandı.';
              show({message:state,roll:result.die??null,successes:result.successes,failures:result.failures,status:result.status});
              panel.open=true;
              await loadSnapshot(true);
            }
          }
        });
      }
    }
    setInterval(mount, 1500);
  })();
