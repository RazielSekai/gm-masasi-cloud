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
  // Exact legacy dnd_* functions intentionally retained by the S-02 SQL grants.
  // All other legacy dnd_* endpoints fail closed in the client as well.
  const S02_ALLOWED_LEGACY_DND_RPCS=new Set([
    'dnd_apply_gm_update_v4','dnd_get_gm_memory_v1','dnd_publish_gm_reply_v2',
    'dnd_get_gm_inventory_delta_v4','dnd_ack_gm_inventory_batch_v4',
    'dnd_get_gm_update_v4_narrative_retry_status_v1','dnd_apply_gm_update_v4_narrative_retry_v1',
    'dnd_get_narrative_context_v1','dnd_set_narrative_npc_private_agenda_v1',
    'dnd_get_memory_shadow_history_v1','dnd_search_gm_memory_archive_v1',
    'dnd_search_gm_story_archive_v1','dnd_record_memory_shadow_v1',
    'dnd_get_character_library','dnd_save_character_library'
  ]);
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
        try{return {data:await s02Ability(a.p_ability,typeof pendingStoryRollRequests==='function'?pendingStoryRollRequests()[0]||null:null),error:null};}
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
    if(n===name && name.startsWith('dnd_') && !S02_ALLOWED_LEGACY_DND_RPCS.has(name)){
      throw new Error('Bu eski RPC S-02 güvenlik geçişinde kapalı. İşlem güvenli sunucu yoluna taşınmalı.');
    }
    const result=await supabase.rpc(n,p);
    if(name==='dnd_submit_action' && !result.error) s02Pending=null;
    return result;
  }
  function s02NormalizeSkillText(value){
    return String(value||'').toLocaleLowerCase('tr-TR').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/ı/g,'i');
  }
  function s02SkillFromStoryContext(context){
    const text=s02NormalizeSkillText(context);
    const map=[
      [/\bgozdagi\b/,'intimidation'],[/\bgizlilik\b/,'stealth'],
      [/\bikna\b/,'persuasion'],[/\baldatma\b/,'deception'],
      [/\bsezgi\b/,'insight'],[/\balgi\b|\bgozlem\b/,'perception'],
      [/\barastirma\b/,'investigation'],[/\bakrobasi\b/,'acrobatics'],
      [/\batletizm\b/,'athletics'],[/\bgizem\b/,'arcana'],
      [/\btarih\b/,'history'],[/\bdin\b/,'religion'],
      [/\bdoga\b/,'nature'],[/\btip\b/,'medicine'],
      [/\bhayvan idaresi\b/,'animal_handling'],[/\bgosteri\b/,'performance'],
      [/\bel cabuklugu\b/,'sleight_of_hand'],[/\bhayatta kalma\b/,'survival']
    ];
    for(const [pattern,skill] of map)if(pattern.test(text))return skill;
    return null;
  }
  async function s02StoryActionId(requestKey,memberId){
    const seed='GM-S02-STORY-ROLL-V1|'+String(session?.code||'').toUpperCase()+'|'+String(memberId||'')+'|'+String(requestKey||'');
    let hex='';
    if(globalThis.crypto?.subtle&&typeof TextEncoder!=='undefined'){
      const digest=await globalThis.crypto.subtle.digest('SHA-256',new TextEncoder().encode(seed));
      hex=[...new Uint8Array(digest)].slice(0,16).map(x=>x.toString(16).padStart(2,'0')).join('');
    }else{
      const hash=(start)=>{let h=start>>>0;for(let i=0;i<seed.length;i++)h=Math.imul(h^seed.charCodeAt(i),0x01000193)>>>0;return h.toString(16).padStart(8,'0');};
      hex=hash(0x811c9dc5)+hash(0x9e3779b9)+hash(0x85ebca6b)+hash(0xc2b2ae35);
    }
    const chars=hex.slice(0,32).split('');
    chars[12]='5';chars[16]=(parseInt(chars[16],16)&3|8).toString(16);
    const id=chars.join('');
    return id.slice(0,8)+'-'+id.slice(8,12)+'-'+id.slice(12,16)+'-'+id.slice(16,20)+'-'+id.slice(20);
  }
  function s02CaptureStoryRollActions(turnNo,messages){
    const latest=new Map();
    for(const row of Array.isArray(messages)?messages:[]){
      if(row?.kind!=='action'||Number(row.turn_no)!==Number(turnNo)||!row.player_id)continue;
      const content=String(row.content||'').trim();if(!content)continue;
      const key=String(row.player_id);const prior=latest.get(key);
      if(!prior||Number(row.id||0)>=Number(prior.id||0))latest.set(key,{memberId:key,content,id:row.id});
    }
    return [...latest.values()];
  }
  async function s02IssueStoryRollPermits(actionSources){
    if(!session?.gmKey)throw new Error('Oyun Yöneticisi oturumu doğrulanamadı.');
    const messages=Array.isArray(snapshot?.messages)?snapshot.messages:[];
    const gmMessage=[...messages].reverse().find(row=>row?.kind==='gm');
    if(!gmMessage)return {issued:0,failed:0,requested:0};
    const content=String(gmMessage.content||'');
    const re=/\[\[ZAR_ISTEGI:(?:([0-9a-f-]{36}):)?(str|dex|con|int|wis|cha):(\d{1,2}):(kurtarma|kontrol)\]\]/gi;
    const sources=Array.isArray(actionSources)?actionSources:[];
    let match,index=0,issued=0,failed=0,requested=0;
    while((match=re.exec(content))!==null){
      const markerIndex=index++;
      const requestKey=String(gmMessage.id||gmMessage.turn_no||'gm')+':'+markerIndex+':'+match[0];
      const targetId=String(match[1]||'');
      const recipients=targetId?sources.filter(x=>String(x.memberId)===targetId):sources;
      if(!recipients.length)continue;
      const context=content.slice(Math.max(0,match.index-180),Math.min(content.length,re.lastIndex+80));
      const skill=match[4].toLowerCase()==='kontrol'?s02SkillFromStoryContext(context):null;
      const mode=/dezavantaj/i.test(context)?'disadvantage':/avantaj/i.test(context)?'advantage':'normal';
      for(const source of recipients){
        requested++;
        try{
          const actionId=await s02StoryActionId(requestKey,source.memberId);
          await s02Call('s02_authorize_story_request',{
            p_code:session.code,p_gm_key:session.gmKey,p_member:source.memberId,
            p_action:actionId,p_content:source.content,p_ability:match[2].toLowerCase(),
            p_skill:skill,p_mode:mode,p_target_number:Number(match[3]),
            p_roll_kind:match[4].toLowerCase()
          });
          issued++;
        }catch(error){
          failed++;
          console.warn('GM zar isteği için izin hazırlanamadı:',{memberId:source.memberId,ability:match[2],error:error?.message});
        }
      }
    }
    return {issued,failed,requested};
  }
  async function s02ManualAbility(ability){
    const permit=document.getElementById('s02-permit')?.value.trim();
    const content=document.getElementById('s02-content')?.value.trim();
    if(!permit||!content)throw new Error('Elle izin aracında izin ve hamle metni gerekli.');
    const roll=await s02Call('s02_roll_v2',{p_code:session.code,p_permit:permit,p_content:content});
    if(roll.result.ability!==ability)throw new Error('İzin seçilen yetenek için değil.');
    s02Pending={...roll,content};s02Show(roll.result);
    return {...roll.result,roll:roll.result.natural};
  }
  async function s02Ability(ability,request=null){
    const pending=request||(typeof pendingStoryRollRequests==='function'?pendingStoryRollRequests()[0]:null);
    if(!pending?.key)throw new Error('Oyun Yöneticisi bu özellik için henüz zar isteği göndermedi.');
    if(pending.ability!==ability)throw new Error('Oyun Yöneticisinin istediği özellik ile seçilen düğme eşleşmiyor.');
    const actionId=await s02StoryActionId(pending.key,session.memberId);
    const roll=await s02Call('s02_roll_story_request',{p_code:session.code,p_action:actionId,p_ability:ability});
    if(roll?.result?.ability!==ability)throw new Error('Zar izni seçilen yetenek için değil.');
    const actionContent=String(roll.content||'').trim();
    if(!actionContent)throw new Error('Yetkili hamle kaydı bulunamadı. Oyun Yöneticisi yeni zar isteği oluşturmalı.');
    s02Pending=null;
    const out=document.getElementById('s02-auto-roll-status');
    if(out)out.textContent='Zar kaydedildi ve Oyun Yöneticisine iletildi: '+roll.result.total+' · ZN '+(roll.target_number??pending.target)+'.';
    s02Show(roll.result);
    return {...roll.result,roll:roll.result.natural};
  }
  function s02Show(value){
    const out=document.getElementById('s02-output');
    if(out) out.textContent=typeof value==='string'?value:JSON.stringify(value,null,2);
  }
  async function s02LoadVisibility(){
    if(!session?.gmKey) throw new Error('GM oturumu gerekli.');
    const data=await s02Call('s02_gm_visibility_content',{p_code:session.code,p_gm_key:session.gmKey});
    s02RenderVisibility(data);
    const world=document.getElementById('s02-public-world-state');
    if(world) world.value=data.public_world_state||'';
    const status=document.getElementById('s02-visibility-status');
    if(status) status.textContent='Liste yüklendi. Hiçbir kayıt kendiliğinden yayımlanmadı.';
    return {messages:(data.messages||[]).length,atlas:(data.atlas||[]).length,journal:(data.journal||[]).length,players:(data.players||[]).length};
  }
  function s02RenderVisibility(data){
    const root=document.getElementById('s02-visibility-list');
    if(!root) return;
    root.replaceChildren();
    const players=Array.isArray(data.players)?data.players:[];
    const groups=[
      {kind:'message',label:'Sohbet ve anlatı',rows:Array.isArray(data.messages)?data.messages:[]},
      {kind:'atlas',label:'Külliyat',rows:Array.isArray(data.atlas)?data.atlas:[]},
      {kind:'journal',label:'Günlük',rows:Array.isArray(data.journal)?data.journal:[]}
    ];
    for(const group of groups){
      const heading=document.createElement('h4');
      heading.textContent=group.label+' ('+group.rows.length+')';
      heading.style.margin='10px 0 4px';
      root.append(heading);
      if(!group.rows.length){
        const empty=document.createElement('p');empty.textContent='Kayıt bulunamadı.';root.append(empty);continue;
      }
      for(const record of group.rows){
        const card=document.createElement('div');
        card.style.cssText='border:1px solid #555;border-radius:6px;padding:7px;margin:5px 0;display:grid;gap:5px';
        const title=document.createElement('strong');
        const prefix=group.kind==='atlas'?(record.entry_type||'Kayıt'):group.kind==='journal'?(record.chapter_title||'Günlük'):(record.kind||'Mesaj');
        title.textContent=group.kind==='message'?(record.name||record.key||'İsimsiz kayıt'):prefix+' · '+(record.name||record.key||'İsimsiz kayıt');
        card.append(title);
        const summary=document.createElement('small');
        summary.textContent=(record.summary||'').slice(0,240)+(record.has_archive?' · Tam anlatı arşivi var':'');
        summary.style.cssText='opacity:.82;overflow-wrap:anywhere';
        card.append(summary);
        const controls=document.createElement('div');
        controls.style.cssText='display:grid;grid-template-columns:1fr 1fr auto;gap:5px;align-items:center';
        const visibility=document.createElement('select');
        visibility.setAttribute('aria-label','Görünürlük');
        for(const [value,label] of [['gm_only','Gizli (GM)'],['party','Partiye açık'],['owner','Tek oyuncuya özel']]){
          const option=document.createElement('option');option.value=value;option.textContent=label;visibility.append(option);
        }
        visibility.value=record.visibility||'gm_only';
        const owner=document.createElement('select');
        owner.setAttribute('aria-label','İçerik sahibi');
        const placeholder=document.createElement('option');placeholder.value='';placeholder.textContent='Oyuncu seç';owner.append(placeholder);
        for(const player of players){
          const option=document.createElement('option');option.value=player.id;option.textContent=player.display_name||player.id;owner.append(option);
        }
        owner.value=record.owner_player_id||'';
        owner.hidden=visibility.value!=='owner';
        visibility.addEventListener('change',()=>{owner.hidden=visibility.value!=='owner';});
        const save=document.createElement('button');
        save.type='button';save.textContent='Uygula';
        save.addEventListener('click',async()=>{
          try{
            if(visibility.value==='owner'&&!owner.value) throw new Error('Özel yayın için bir oyuncu seçin.');
            save.disabled=true;
            await s02Call('s02_set_content_visibility',{
              p_code:session.code,p_gm_key:session.gmKey,p_kind:group.kind,
              p_record_id:record.id,p_visibility:visibility.value,
              p_owner_player_id:visibility.value==='owner'?owner.value:null
            });
            const status=document.getElementById('s02-visibility-status');
            if(status) status.textContent='Kaydedildi: '+(record.name||record.key||'kayıt');
            await s02LoadVisibility();
          }catch(e){
            const status=document.getElementById('s02-visibility-status');
            if(status) status.textContent=e.message;
          }finally{save.disabled=false;}
        });
        controls.append(visibility,owner,save);card.append(controls);root.append(card);
      }
    }
  }
  async function s02PublishWorldState(){
    if(!session?.gmKey) throw new Error('GM oturumu gerekli.');
    const field=document.getElementById('s02-public-world-state');
    const value=field?.value||'';
    if(value.length>8000) throw new Error('Dünya özeti 8000 karakteri aşamaz.');
    await s02Call('s02_publish_world_state',{
      p_code:session.code,p_gm_key:session.gmKey,p_public_world_state:value
    });
    const status=document.getElementById('s02-visibility-status');
    if(status) status.textContent=value.trim()?'Oyunculara açık dünya özeti yayımlandı.':'Oyunculara açık dünya özeti kaldırıldı.';
    return 'Dünya özeti kaydedildi.';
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
        '<details id="s02-publish" style="border-top:1px solid #555;padding-top:8px"><summary>Külliyat ve Günlük yayınlama</summary>'+
        '<p>Varsayılan kayıtlar gizlidir. Her kaydı tek tek yayımlayın.</p>'+
        '<button id="s02-visibility-load">Kayıtları yükle / yenile</button>'+
        '<div id="s02-visibility-status" role="status" style="white-space:pre-wrap"></div>'+
        '<div id="s02-visibility-list"></div>'+
        '<label>Oyunculara açık dünya özeti <textarea id="s02-public-world-state" maxlength="8000" rows="4"></textarea></label>'+
        '<button id="s02-world-publish">Dünya özetini yayımla</button></details>'+
        '<div id="s02-auto-roll-status" role="status" style="font-size:12px;line-height:1.5;color:#d8c7a2">Oyun Yöneticisi zar istediğinde ilgili özellik düğmesine bir kez basman yeterli.</div>'+
        '<details id="s02-manual-permit-tools"><summary>Gelişmiş izin araçları</summary>'+
        '<label>Hamle metni <textarea id="s02-content"></textarea></label>'+
        '<label>Yetenek <select id="s02-ability"><option>str</option><option>dex</option><option>con</option><option>int</option><option>wis</option><option>cha</option></select></label>'+
        '<label>Beceri kodu <input id="s02-skill"></label>'+
        '<label>Durum <select id="s02-mode"><option>normal</option><option>advantage</option><option>disadvantage</option></select></label>'+
        '<div id="s02-gm2"><button id="s02-issue">Zara izin ver</button><button id="s02-revoke">İzni kaldır</button></div>'+
        '<label>İzin kimliği <input id="s02-permit"></label>'+
        '<button id="s02-roll">Yetkili zarı at</button><button id="s02-send">Makbuzla hamleyi gönder</button>'+
        '<button id="s02-recover">Kendi zarlarımı getir</button></details>'+
        '<label>Eski üyelik taşıma anahtarı <input id="s02-claim-token" type="password"></label><button id="s02-claim">Üyeliği taşı</button>'+
        '<pre id="s02-output" style="white-space:pre-wrap;overflow-wrap:anywhere"></pre></div>';
      document.body.append(s02Panel);
      const val=id=>document.getElementById('s02-'+id).value.trim();
      const bind=(id,fn)=>document.getElementById('s02-'+id).onclick=async()=>{
        try{const v=await fn();if(v!==undefined)s02Show(v);}catch(e){console.error('S-02 panel action failed:',e);s02Show(e.message);}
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
      bind('roll',()=>s02ManualAbility(val('ability')));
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
      bind('visibility-load',s02LoadVisibility);
      bind('world-publish',s02PublishWorldState);
    }
    s02Panel.hidden=false;
    document.getElementById('s02-gm').hidden=!session.gmKey;
    document.getElementById('s02-gm2').hidden=!session.gmKey;
    document.getElementById('s02-manual-permit-tools').hidden=!session.gmKey;
    document.getElementById('s02-publish').hidden=!session.gmKey;
  }
  setInterval(s02Mount,1200);
