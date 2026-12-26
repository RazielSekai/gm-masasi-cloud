import {
  buildNpcInitiativePlanV1,
  computeNpcCombatProfileDigest,
  validateNpcCombatProfileV1,
  type NpcCombatProfileV1,
} from "./npc-combat-profile.v1.ts";

const ROOM_ID="10000000-0000-4000-8000-000000000001";
const GM_ID="70000000-0000-4000-8000-000000000001";
const ENCOUNTER_ID="80000000-0000-4000-8000-000000000001";

function baseProfile(dex:number): Omit<NpcCombatProfileV1,"contentDigest"> {
  return {
    schemaVersion:1,
    roomId:ROOM_ID,
    actorId:"npc:goblin-scout",
    name:"Goblin İzci",
    entityKind:"npc",
    ruleset:"dnd5e-2014",
    statBlock:{
      size:"small",
      creatureType:"humanoid (goblinoid)",
      armorClass:15,
      hitPoints:{current:7,maximum:7,temporary:0},
      hitDice:"2d6",
      abilityScores:{str:8,dex,con:10,int:10,wis:8,cha:8},
      savingThrowBonuses:{},
      skillBonuses:{stealth:6},
      proficiencyBonus:2,
      speed:{walk:30},
      senses:{darkvision:60,passivePerception:9},
      challengeRating:"1/4",
      passivePerception:9,
      traits:[],
      actions:[],
    },
    provenance:{
      kind:"gm_authored",
      sourceTitle:"GM tarafından oluşturuldu",
      sourcePage:null,
      referenceId:null,
      sourceDigest:null,
      ruleset:"dnd5e-2014",
      notes:"CORE-01A sentetik test profili",
    },
    revision:1,
    approval:{
      status:"draft",
      approvedBy:null,
      approvedAt:null,
      approvedDigest:null,
    },
  };
}

async function approvedProfile(dex:number):Promise<NpcCombatProfileV1>{
  const draft=baseProfile(dex);
  const contentDigest=await computeNpcCombatProfileDigest(draft as NpcCombatProfileV1);
  return {
    ...draft,
    contentDigest,
    approval:{
      status:"approved",
      approvedBy:GM_ID,
      approvedAt:"2026-12-26T10:00:00.000Z",
      approvedDigest:contentDigest,
    },
  };
}

Deno.test("NPC combat profile validates against the canonical A16.16 stat block contract",async()=>{
  const profile=await approvedProfile(14);
  const result=await validateNpcCombatProfileV1(profile,{requireApproved:true});
  if(!result.valid) throw new Error("Valid A16.16 stat block was rejected: "+result.errors.join("; "));
});

Deno.test("NPC initiative plan derives only d20 plus the approved DEX modifier",async()=>{
  const profile=await approvedProfile(14);
  const result=await buildNpcInitiativePlanV1(profile,{encounterId:ENCOUNTER_ID,roomId:ROOM_ID,revision:1});
  if(!result.ok) throw new Error(result.errors.join("; "));
  if(result.plan.dexScore!==14 || result.plan.dexModifier!==2 ||
     result.plan.formula!=="1d20 + DEX" ||
     result.plan.diceAuthority!=="S02_DICE_OWNER" ||
     result.plan.rollRequired!==true ||
     "natural" in result.plan || "total" in result.plan || "roll" in result.plan) {
    throw new Error("Initiative plan included wrong modifier or fabricated a dice result: "+JSON.stringify(result.plan));
  }
});

Deno.test("NPC DEX modifiers use the A16.16 5e ability modifier calculation",async()=>{
  const cases:[[number,number]]|Array<[number,number]>=[
    [1,-5],[8,-1],[9,-1],[10,0],[11,0],[12,1],[14,2],[19,4],[20,5],[30,10],
  ];
  for(const [dex,expected] of cases){
    const profile=await approvedProfile(dex);
    const result=await buildNpcInitiativePlanV1(profile,{encounterId:ENCOUNTER_ID,roomId:ROOM_ID,revision:1});
    if(!result.ok || result.plan.dexModifier!==expected){
      throw new Error("DEX "+dex+" expected modifier "+expected+", got "+JSON.stringify(result));
    }
  }
});

Deno.test("Unapproved, retired, cross-room and digest-mutated profiles cannot generate initiative plans",async()=>{
  const draft=baseProfile(14);
  const draftDigest=await computeNpcCombatProfileDigest(draft as NpcCombatProfileV1);
  const unapproved={...draft,contentDigest:draftDigest};
  const unapprovedResult=await buildNpcInitiativePlanV1(unapproved,{encounterId:ENCOUNTER_ID,roomId:ROOM_ID,revision:1});
  if(unapprovedResult.ok) throw new Error("Draft NPC profile produced an initiative plan.");

  const approved=await approvedProfile(14);
  const retired={...approved,approval:{...approved.approval,status:"retired" as const}};
  const retiredResult=await buildNpcInitiativePlanV1(retired,{encounterId:ENCOUNTER_ID,roomId:ROOM_ID,revision:1});
  if(retiredResult.ok) throw new Error("Retired NPC profile produced an initiative plan.");

  const crossRoom=await buildNpcInitiativePlanV1(approved,{encounterId:ENCOUNTER_ID,roomId:"20000000-0000-4000-8000-000000000002",revision:1});
  if(crossRoom.ok) throw new Error("Cross-room NPC stat profile was accepted.");

  const mutated=structuredClone(approved);
  (mutated.statBlock.abilityScores as Record<string,unknown>).dex=18;
  const mutatedResult=await buildNpcInitiativePlanV1(mutated,{encounterId:ENCOUNTER_ID,roomId:ROOM_ID,revision:1});
  if(mutatedResult.ok) throw new Error("Stat-block mutation kept the old approved digest.");
});

Deno.test("NPC stat block rejects missing/out-of-range DEX and malformed hit point data",async()=>{
  for(const dex of [0,31,10.5]){
    const draft=baseProfile(dex);
    const digest=await computeNpcCombatProfileDigest(draft as NpcCombatProfileV1);
    const profile={...draft,contentDigest:digest};
    const result=await validateNpcCombatProfileV1(profile);
    if(result.valid) throw new Error("Invalid DEX "+dex+" was accepted.");
  }

  const bad=baseProfile(14);
  (bad.statBlock.hitPoints as Record<string,unknown>).current=99;
  const digest=await computeNpcCombatProfileDigest(bad as NpcCombatProfileV1);
  const result=await validateNpcCombatProfileV1({...bad,contentDigest:digest});
  if(result.valid) throw new Error("Current HP above maximum was accepted.");
});

Deno.test("Official 2014 source provenance requires a source page and rejects 2024 ruleset",async()=>{
  const base=baseProfile(14);
  base.provenance={
    kind:"official_2014",
    sourceTitle:"Monster Manual",
    sourcePage:null,
    referenceId:"MM-GOBLIN",
    sourceDigest:null,
    ruleset:"dnd5e-2014",
    notes:null,
  };
  let digest=await computeNpcCombatProfileDigest(base as NpcCombatProfileV1);
  let result=await validateNpcCombatProfileV1({...base,contentDigest:digest});
  if(result.valid) throw new Error("Official source without a page was accepted.");

  const changed=baseProfile(14);
  (changed as unknown as {ruleset:string}).ruleset="dnd5e-2024";
  digest=await computeNpcCombatProfileDigest(changed as NpcCombatProfileV1);
  result=await validateNpcCombatProfileV1({...changed,contentDigest:digest});
  if(result.valid) throw new Error("2024 NPC stat block entered the 2014 profile.");
});


Deno.test("NPC combat profile JSON Schema references the canonical A16.16 statBlock definition",async()=>{
  const schemaText=await Deno.readTextFile(new URL("./NPC_COMBAT_PROFILE_V1.schema.json",import.meta.url));
  const schema=JSON.parse(schemaText);
  const combatantSchemaText=await Deno.readTextFile(new URL(
    "../../../GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU/schemas/combatant.v1.schema.json",
    import.meta.url
  ));
  const combatantSchema=JSON.parse(combatantSchemaText);
  if(schema.$id!=="https://gm-masasi.invalid/schemas/npc-combat-profile.v1.schema.json" ||
     schema.properties.statBlock.$ref!=="combatant.v1.schema.json#/$defs/statBlock" ||
     schema.properties.ruleset.const!=="dnd5e-2014" ||
     combatantSchema.$id!=="https://gm-masasi.invalid/schemas/combatant.v1.schema.json" ||
     !combatantSchema.$defs?.statBlock ||
     !combatantSchema.$defs.statBlock.properties?.abilityScores) {
    throw new Error("NPC combat profile schema drifted from the canonical A16.16 statBlock/2014 contract.");
  }
  const approval=schema.properties.approval;
  if(!approval.properties.approvedDigest || !schema.properties.contentDigest) {
    throw new Error("NPC profile approval is not content-digest bound.");
  }
});
