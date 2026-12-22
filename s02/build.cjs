const fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const source=process.argv[2];
if(!source)throw Error('Usage: node build.cjs <A16.35.0 HTML>');
const original=fs.readFileSync(source,'utf8');
const inline=fs.readFileSync(path.join(__dirname,'inline.js'),'utf8');
function once(s,a,b){
  if(s.split(a).length!==2)throw Error('Expected exactly one anchor: '+a);
  return s.replace(a,()=>b);
}
let h=once(original,'  async function rpc(name,args,options={}){',inline+'\n  async function rpc(name,args,options={}){');
h=once(h,'let request=supabase.rpc(name,args);','let request=s02Route(name,args);');
h=once(h,
  "const data=await rpc('dnd_roll_dice',{p_room_code:session.code,p_invite_key:session.inviteKey,p_member_id:session.memberId,p_sides:sides,p_count:count,p_modifier:modifier,p_context:context});",
  "const data=await s02Call('s02_free_roll',{p_code:session.code,p_invite:session.inviteKey,p_sides:sides,p_count:count});");
h=once(h, "  const DEFAULT_CONFIG = {\n    url: 'https://bfngnzjgozrlpaavlhjk.supabase.co',\n    key: 'sb_publishable_5hTGXmJUzy0PEV8eA_LlSg_Ln2iOS1E'\n  };",
  "  const DEFAULT_CONFIG = {url:'',key:''};");
const start=h.indexOf('      // Eşya ile değişen etkin özellik puanı');
const end=h.indexOf('      if(request)markStoryRollRequestConsumed(request,data);',start);
if(start<0||end<0)throw Error('Ability check anchors missing');
h=h.slice(0,start)+'      const data=await s02Ability(key,request);\n'+h.slice(end);
h=once(h,'GM Masası A16.35.0 — S-01 Güvenli Snapshot ve GM Hafıza Ayrımı',
  'GM Masası A16.35.0 + S-02 — S-01 Güvenli Snapshot ve GM Hafıza Ayrımı');
if(/sb_secret_[A-Za-z0-9_-]{16,}/.test(h))throw Error('Secret key found');
for(const jwt of h.match(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g)||[]){
  try{if(JSON.parse(Buffer.from(jwt.split('.')[1],'base64url')).role==='service_role')throw Error('SERVICE_ROLE_FOUND');}
  catch(e){if(e.message==='SERVICE_ROLE_FOUND')throw e;}
}
const out=path.resolve('outputs/GM_Masasi_A16_35_0_S02.html');
fs.writeFileSync(out,h,'utf8');
const sha=crypto.createHash('sha256').update(h).digest('hex');
const calls=new Map();
for(const m of original.matchAll(/\brpc\(\s*['"]([^'"]+)['"]/g)){
  const line=original.slice(0,m.index).split('\n').length;
  const prior=original.slice(0,m.index);const f=[...prior.matchAll(/\b(?:async\s+)?function\s+([\w$]+)\s*\(/g)].at(-1)?.[1]||'üst düzey';
  const entry=calls.get(m[1])||[];entry.push({line,f});calls.set(m[1],entry);
}
const rows=[...calls].map(([n,loc])=>{
  const mapped=['dnd_create_room','dnd_join_room','dnd_get_player_snapshot_v1','dnd_save_character_v4','dnd_submit_chat','dnd_update_quick_stats','dnd_get_journal_archive','dnd_submit_action','dnd_roll_dice','dnd_roll_ability_check'].includes(n);
  const status=n==='dnd_roll_dice'?'Serbest ekranı S-02; diğer mekanik çağrılar engelli ve geçiş bekliyor':
    ['dnd_grant_test_xp','dnd_debug_character_ability_parity'].includes(n)?'Eski test/tanı RPC kapalı':
    mapped?'S-02 yönlendirmesi':'Mevcut RPC; sunucu izniyle doğrulanmalı';
  return '| '+n+' | '+[...new Set(loc.map(x=>x.f))].join(', ')+' | '+loc.map(x=>x.line).join(', ')+' | '+status+' |';
});
for(const m of original.matchAll(/\brpc\(\s*([A-Za-z_$][\w$]*)\s*,/g)){
  if(original.slice(Math.max(0,m.index-10),m.index).includes('function'))continue;
  const line=original.slice(0,m.index).split('\n').length;
  const f=[...original.slice(0,m.index).matchAll(/\b(?:async\s+)?function\s+([\w$]+)\s*\(/g)].at(-1)?.[1]||'üst düzey';
  rows.push('| '+m[1]+' (dinamik) | '+f+' | '+line+' | Çalışma zamanında RPC izin listesiyle doğrulanmalı |');
}
fs.writeFileSync('work/s02v2/rpc-inventory.md','# A16.35.0 RPC envanteri\n\nKaynak satırları özgün HTML dosyasına aittir. Dinamik RPC adları ayrıca incelenmelidir.\n\n| RPC | Bölüm | Satır | Geçiş |\n|---|---|---|---|\n'+rows.join('\n')+'\n', 'utf8');
console.log(JSON.stringify({out,sha256:sha,bytes:Buffer.byteLength(h),rpcCount:calls.size}));
