  // S-02. This code runs inside the standalone A16.35 application closure.
  let s02AuthPromise=null, s02Pending=null, s02Panel=null, s02Reviewed=null;
  async function s02Ready(){
    if(!supabase && !connect()) throw new Error('Supabase bağlantısı eksik.');
    if(!s02AuthPromise) s02AuthPromise=(async()=>{
      try { const k='gm_s02_storage_probe'; localStorage.setItem(k,'1'); localStorage.removeItem(k); }
      catch { throw new Error('Oturum depolaması kullanılamıyor. Dosyayı localhost üzerinden açın.'); }
      const current=await supabase.auth.getSession();
      if(current.error) throw current.error;
      if(current.data.session) return current.data.session;
      const next=await supabase.auth.signInAnonymously();
      if(next.error || !next.data.session) throw new Error(next.error?.message||'Anonim Auth etkin değil.');
      return next.data.session;
    })().catch(e=>{s02AuthPromise=null;throw e;});
    return s02AuthPromise;
  }
  async function s02Call(name,args){
    await s02Ready();
    const response=await supabase.rpc(name,args);
    if(response.error) throw new Error(response.error.message);
    return response.data;
  }
  async function s02Route(name,a={}){
    await s02Ready();
    let n=name, p=a;
    const code=a.p_room_code, invite=a.p_invite_key;
    switch(name){
      case 'dnd_create_room': n='s02_create_room';p={p_name:a.p_room_name,p_player_name:a.p_player_name};break;
      case 'dnd_join_room': n='s02_join';p={p_code:code,p_invite:invite,p_name:a.p_display_name};break;
      case 'dnd_get_player_snapshot_v1':
        if(session?.gmKey){n='s02_gm_snapshot';p={p_code:code,p_gm_key:session.gmKey};}
        else {n='s02_snapshot';p={p_code:code,p_invite:invite};}break;
      case 'dnd_roll_ability_check':
        try{return {data:await s02Ability(a.p_ability),error:null};}
        catch(e){return {data:null,error:{message:e.message}};}
      case 'dnd_save_character_v4': n='s02_save';p={p_code:code,p_invite:invite,p_character:a.p_character};break;
      case 'dnd_submit_chat': n='s02_chat';p={p_code:code,p_invite:invite,p_content:a.p_content};break;
      case 'dnd_update_quick_stats': n='s02_quick_stats';p={p_code:code,p_invite:invite,p_hp:a.p_hp,p_xp:a.p_xp};break;
      case 'dnd_get_journal_archive': n='s02_journal';p={p_code:code,p_invite:invite,p_source:a.p_source_message_id};break;
      case 'dnd_submit_action':
        if(s02Pending){
          if(s02Pending.content!==String(a.p_content||'').trim()) throw new Error('Hamle metni zar iznindeki metinle aynı olmalı.');
          n='s02_submit_v2';p={p_code:code,p_invite:invite,p_action:s02Pending.action_id,
            p_receipt:s02Pending.receipt_id,p_content:a.p_content};
        } else {n='s02_action_text';p={p_code:code,p_invite:invite,p_content:a.p_content};}
        break;
      case 'dnd_roll_dice':
        throw new Error('Bu mekanik zar için S-02 panelinden GM izni alın.');
    }
    const result=await supabase.rpc(n,p);
    if(name==='dnd_submit_action' && !result.error) s02Pending=null;
    return result;
  }
  async function s02Ability(ability){
    const permit=document.getElementById('s02-permit')?.value.trim();
    const content=document.getElementById('s02-content')?.value.trim();
    if(!permit||!content) throw new Error('S-02 panelinde GM iznini ve hamle metnini girin.');
    const roll=await s02Call('s02_roll_v2',{p_code:session.code,p_permit:permit,p_content:content});
    if(roll.result.ability!==ability) throw new Error('İzin seçilen yetenek için değil.');
    s02Pending={...roll,content};
    s02Show(roll.result);
    return {...roll.result,roll:roll.result.natural};
  }
  function s02Show(value){
    const out=document.getElementById('s02-output');
    if(out) out.textContent=typeof value==='string'?value:JSON.stringify(value,null,2);
  }
  function s02Mount(){
    if(!document.body) return;
    if(!session?.code){if(s02Panel) s02Panel.hidden=true;return;}
    if(!s02Panel){
      s02Panel=document.createElement('details');s02Panel.id='s02-panel';
      s02Panel.style.cssText='position:fixed;right:12px;bottom:12px;z-index:99999;background:#202127;color:white;border:1px solid #777;border-radius:8px;padding:10px;width:min(350px,90vw);max-height:75vh;overflow:auto;font:14px system-ui';
      s02Panel.innerHTML='<summary>S-02 · Kimlik ve zar</summary><div style="display:grid;gap:6px;padding-top:8px">'+
        '<label>Üye kimliği <input id="s02-member"></label>'+
        '<label>Beceri dereceleri (JSON) <textarea id="s02-ranks">{}</textarea></label>'+
        '<div id="s02-gm"><button id="s02-review">Karakteri incele</button> <button id="s02-approve">Onayla</button> <button id="s02-reject">Onayı kaldır</button> <button id="s02-claim-issue">Taşıma anahtarı üret</button></div>'+
        '<label>Hamle metni <textarea id="s02-content"></textarea></label>'+
        '<label>Yetenek <select id="s02-ability"><option>str</option><option>dex</option><option>con</option><option>int</option><option>wis</option><option>cha</option></select></label>'+
        '<label>Beceri kodu <input id="s02-skill"></label>'+
        '<label>Durum <select id="s02-mode"><option>normal</option><option>advantage</option><option>disadvantage</option></select></label>'+
        '<div id="s02-gm2"><button id="s02-issue">Zara izin ver</button><button id="s02-revoke">İzni kaldır</button></div>'+
        '<label>İzin kimliği <input id="s02-permit"></label>'+
        '<button id="s02-roll">Yetkili zarı at</button><button id="s02-send">Makbuzla hamleyi gönder</button>'+
        '<button id="s02-recover">Kendi zarlarımı getir</button>'+
        '<label>Eski üyelik taşıma anahtarı <input id="s02-claim-token" type="password"></label><button id="s02-claim">Üyeliği taşı</button>'+
        '<pre id="s02-output" style="white-space:pre-wrap;overflow-wrap:anywhere"></pre></div>';
      document.body.append(s02Panel);
      const val=id=>document.getElementById('s02-'+id).value.trim();
      const bind=(id,fn)=>document.getElementById('s02-'+id).onclick=async()=>{
        try{const v=await fn();if(v!==undefined)s02Show(v);}catch(e){s02Show(e.message);}
      };
      const gm=()=>{if(!session?.gmKey)throw new Error('GM oturumu gerekli.');return {p_code:session.code,p_gm_key:session.gmKey};};
      bind('review',async()=>{
        const j=await s02Call('s02_review_sheet',{...gm(),p_member:val('member')});
        s02Reviewed={member:val('member'),revision:j.revision};return j;
      });
      bind('approve',async()=>{
        if(!s02Reviewed||s02Reviewed.member!==val('member'))throw new Error('Önce karakteri inceleyin.');
        await s02Call('s02_approve_v2',{...gm(),p_member:val('member'),p_revision:s02Reviewed.revision,p_ranks:JSON.parse(val('ranks'))});
        return 'Onaylandı.';
      });
      bind('reject',()=>s02Call('s02_reject_sheet',{...gm(),p_member:val('member')}).then(()=> 'Onay kaldırıldı.'));
      bind('claim-issue',()=>s02Call('s02_issue_claim',{...gm(),p_member:val('member')}));
      bind('issue',async()=>{
        const id=await s02Call('s02_authorize',{...gm(),p_member:val('member'),p_action:crypto.randomUUID(),
          p_content:val('content'),p_ability:val('ability'),p_skill:val('skill')||null,p_mode:val('mode')});
        document.getElementById('s02-permit').value=id;return 'İzin: '+id;
      });
      bind('revoke',()=>s02Call('s02_revoke_permit',{...gm(),p_permit:val('permit')}).then(()=> 'İzin kaldırıldı.'));
      bind('roll',()=>s02Ability(val('ability')));
      bind('send',async()=>{
        if(!s02Pending)throw new Error('Önce makbuzu alın.');
        const v=await s02Call('s02_submit_v2',{p_code:session.code,p_invite:session.inviteKey,
          p_action:s02Pending.action_id,p_receipt:s02Pending.receipt_id,p_content:val('content')});
        s02Pending=null;await loadSnapshot(true);return v;
      });
      bind('recover',async()=>{
        const rows=await s02Call('s02_recover',{p_code:session.code});
        if(rows.length){const last=rows[rows.length-1];document.getElementById('s02-permit').value=last.permit_id;}
        return rows;
      });
      bind('claim',async()=>{
        const id=await s02Call('s02_claim',{p_code:session.code,p_token:val('claim-token')});
        session.memberId=id;saveJson(STORE_SESSION,session);await enterRoom();return 'Üyelik taşındı.';
      });
    }
    s02Panel.hidden=false;
    document.getElementById('s02-gm').hidden=!session.gmKey;
    document.getElementById('s02-gm2').hidden=!session.gmKey;
  }
  setInterval(s02Mount,1200);
