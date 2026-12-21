/* GM Masası A16.16 — A16.15 REFERANS ALINTILARI (BİREBİR, DEĞİŞTİRİLMEMİŞ)
 *
 * Kaynak dosya : 01_A16_15_REFERANS_UYGULAMA.html
 * Kaynak SHA256: 9f23a9848b608140a8f8f511e6f32a92866f2f07581299512bcce5c2ae69e764
 * Amaç         : Yalnızca TEST. Ortak Savaşçı Motoru'nun hasar/sonuç semantiğinin
 *                A16.15 oyuncu motoruyla bire bir eşitliğini kanıtlamak (kabul testleri C. bölümü).
 * Üretim kodu bu dosyayı ASLA yüklemez. Fonksiyon gövdeleri HTML'den otomatik kopyalandı;
 * alıntıların SHA-256 değerleri reference/a1615-excerpts.manifest.json içindedir.
 * Bağımlı olduğu (burada TANIMLANMAYAN) A16.15 parçaları testte stub'lanır:
 *   characterDamageDefenses, inventoryAddTimedCondition.
 */
const clamp=(n,min,max)=>Math.min(max,Math.max(min,Number.isFinite(Number(n))?Number(n):min));

function normalizeFeatSearch(value){return String(value||'').toLocaleLowerCase('tr-TR').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/ı/g,'i');}

function conditionAliasMatch(condition,token){
    const label=normalizeFeatSearch(typeof condition==='string'?condition:(condition?.name||condition?.label||''));const aliases={hastalik:['hastalik','disease'],kor:['kor','korluk','blinded'],sagir:['sagir','sagirluk','deafened'],felc:['felc','paralyzed'],zehirlen:['zehirlen','poisoned'],bitkin:['bitkin','bitkinlik','exhaustion'],gorunmez:['gorunmez','invisible']};return (aliases[token]||[token]).some(alias=>label.includes(normalizeFeatSearch(alias)));
  }

function resolveIncomingDamageEvents(character,events){
    const defense=characterDamageDefenses(character);const details=[];let total=0;
    for(const event of events||[]){const type=String(event.type);const amount=Math.max(0,Math.floor(Number(event.amount)||0));const immune=defense.immunities.includes(type);const nonmagical=event.magical===false||event.nonmagical_weapon===true;const nonmagicalRes=nonmagical&&defense.resistances.includes('nonmagical');const typedRes=defense.resistances.includes(type);const resisted=!immune&&(defense.allDamageResistance||typedRes||nonmagicalRes||(defense.dungeonDelver&&event.source_kind==='trap'));const vulnerable=!immune&&defense.vulnerabilities.includes(type);
      const hamReduction=defense.heavyArmorMaster&&event.nonmagical_weapon===true&&['bludgeoning','piercing','slashing'].includes(type)?3:0;const afterFlat=Math.max(0,amount-hamReduction);let final=immune?0:resisted&&vulnerable?afterFlat:resisted?Math.floor(afterFlat/2):vulnerable?afterFlat*2:afterFlat;total+=final;
      details.push({source:event.source||'Hasar',type,amount,flatReduction:hamReduction,immune,resisted:resisted&&!vulnerable,vulnerable:vulnerable&&!resisted,resistanceAndVulnerabilityCancel:resisted&&vulnerable,final});
    }
    return {events:details,total,rawTotal:(events||[]).reduce((n,e)=>n+Math.max(0,Math.floor(Number(e.amount)||0)),0)};
  }

function inventoryApplyResolvedOutcome(current,state,outcome,gameTime=0){
    const next={hp:Number(current?.hp)||0,tempHp:Number(current?.tempHp)||0,conditions:Array.isArray(current?.conditions)?[...current.conditions]:[],changed:false,notices:[]};
    if(!outcome||outcome.targetScope!=='self')return next;
    if(outcome.kind==='damage'||outcome.kind==='damage_and_condition'){
      const beforeHp=next.hp,beforeTempHp=next.tempHp;
      const resolution=resolveIncomingDamageEvents(current,[{source:outcome.source||'Eşya etkisi',type:outcome.damageType||'force',amount:Math.max(0,Math.floor(Number(outcome.amount)||0)),magical:outcome.magical!==false,source_kind:'other'}]);
      let amount=resolution.total;const absorbed=Math.min(next.tempHp,amount);next.tempHp-=absorbed;amount-=absorbed;next.hp=clamp(next.hp-amount,0,Number(current?.maxHp)||next.hp);next.changed=next.hp!==beforeHp||next.tempHp!==beforeTempHp;
      if(resolution.total>0)next.notices.push(`${outcome.targetName||current.name||'Karakter'} ${absorbed?'Geçici Can ile '+absorbed+' ':''}${amount} Can kaybetti.`);
      if(outcome.kind==='damage_and_condition'&&outcome.condition){if(!next.conditions.some(x=>conditionAliasMatch(x,normalizeFeatSearch(outcome.condition))))next.conditions.push(outcome.condition);if(Number(outcome.durationSeconds)>0)inventoryAddTimedCondition(state,outcome.condition,outcome.durationSeconds,gameTime,outcome.source);next.changed=true;next.notices.push(`${outcome.condition} durumu uygulandı.`);}
    }else if(outcome.kind==='healing'){const before=next.hp;next.hp=clamp(next.hp+Math.max(0,Number(outcome.amount)||0),0,Number(current?.maxHp)||next.hp);next.changed=next.hp!==before;next.notices.push(`${next.hp-before} Can iyileşti.`);}
    else if(outcome.kind==='temporary_hp'){const before=next.tempHp;next.tempHp=Math.max(next.tempHp,Math.max(0,Number(outcome.amount)||0));next.changed=next.tempHp!==before;}
    else if(outcome.kind==='condition_add'){
      if(!next.conditions.some(x=>conditionAliasMatch(x,normalizeFeatSearch(outcome.condition))))next.conditions.push(outcome.condition);
      if(Number(outcome.durationSeconds)>0)inventoryAddTimedCondition(state,outcome.condition,outcome.durationSeconds,gameTime,outcome.source);
      next.changed=true;next.notices.push(`${outcome.condition} durumu uygulandı${outcome.durationSeconds?` (${outcome.durationSeconds} saniye)`:''}.`);
    }else if(outcome.kind==='condition_remove'){
      const before=next.conditions.length;next.conditions=next.conditions.filter(x=>!conditionAliasMatch(x,normalizeFeatSearch(outcome.condition)));next.changed=next.conditions.length!==before;
    }
    return next;
  }

function inventorySlug(value){return String(value||'').toLocaleLowerCase('tr-TR').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/ı/g,'i').replace(/[^a-z0-9]+/g,'-').replace(/^-|-$/g,'').slice(0,56)||'custom-item';}
