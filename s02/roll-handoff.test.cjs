const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const source=fs.readFileSync(__dirname+'/inline.js','utf8');
const start=source.indexOf('  async function s02Ability(');
const end=source.indexOf('  function s02Show(',start);
assert.ok(start>=0&&end>start);
const code=source.slice(start,end);
async function scenario(){
  const calls=[],context={session:{code:'TEST'},s02Pending:null,s02Show:()=>{},
    document:{getElementById:()=>({value:''})},
    s02Call:async(name,args)=>{
      calls.push({name,args});
      if(name==='s02_resolve_roll_permit')return {permit_id:'permit',content:'approved action'};
      if(name==='s02_roll_v2')return {receipt_id:'receipt',action_id:'action',result:{ability:'wis',natural:12,total:14}};
      throw Error('Unexpected RPC');
    }};
  vm.createContext(context);vm.runInContext(code,context);
  const result=await context.s02Ability('wis',true);
  assert.equal(result.total,14);
  assert.deepEqual(JSON.parse(JSON.stringify(calls)),[
    {name:'s02_resolve_roll_permit',args:{p_code:'TEST',p_ability:'wis'}},
    {name:'s02_roll_v2',args:{p_code:'TEST',p_permit:'permit',p_content:'approved action'}}
  ]);
  assert.equal(context.s02Pending.content,'approved action');
  calls.length=0;
  context.s02Call=async(name)=>{calls.push(name);throw Error('No permission');};
  await assert.rejects(context.s02Ability('wis',true),/No permission/);
  assert.deepEqual(calls,['s02_resolve_roll_permit']);
  await assert.rejects(context.s02Ability('wis'),/GM iznini/);
  console.log('Roll handoff: authorized lookup, server roll, denied lookup and manual guard passed');
}
scenario().catch(e=>{console.error(e);process.exitCode=1;});
