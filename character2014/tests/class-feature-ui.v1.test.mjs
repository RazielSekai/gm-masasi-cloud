import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const htmlPath = fileURLToPath(new URL('../../s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html', import.meta.url));
const html = readFileSync(htmlPath, 'utf8');

test('2014 Rogue Cunning Action Hide reports server Stealth result and bonus-action outcome', () => {
  assert.match(html, /if\(option==='hide'\)\{/);
  assert.match(html, /result\.hidden===true/);
  assert.match(html, /result\.stealth_check/);
  assert.match(html, /passive_perception/);
  assert.match(html, /Gizlenemedin; bonus eylemini harcadın/);
  assert.doesNotMatch(html, /Gizlen henüz görüş\/örtü ve Gizlilik çözümleyicisine bağlı değil/);
});

test('2014 Rogue Cunning Action is exposed as one class feature card', () => {
  assert.match(html, /if\(c\.class==='Rogue'&&lv>=2\)add\('cunning_action'/);
  assert.match(html, /if\(a\.id==='cunning_action'\)/);
  assert.match(html, /id:'cunning_dash',action:'dash',label:'Atıl'/);
  assert.match(html, /id:'cunning_disengage',action:'disengage',label:'Çekil'/);
  assert.match(html, /id:'cunning_hide',action:'hide',label:'Gizlen'/);
  assert.match(html, /Her tur bu üç seçenekten yalnızca birini bonus eylemle kullanabilirsin/);
  assert.match(html, /data-turn-resource="bonus"/);
  assert.match(html, /variants\.filter\(v=>!v\.id\.startsWith\('cunning_'\)\)/);
  assert.match(html, /class-feature-action-card \.turn-action-variants/);
});

test('2014 Rogue stores four class skills and level-gated Expertise choices in the character sheet', () => {
  assert.match(html, /const ROGUE_CLASS_SKILLS_2014=\['acrobatics','athletics','deception','insight','intimidation','investigation','perception','performance','persuasion','sleight_of_hand','stealth'\]/);
  assert.match(html, /const ROGUE_EXPERTISE_SKILLS_2014=SKILL_OPTIONS\.map\(x=>x\[0\]\)/);
  assert.match(html, /expertiseOptions=SKILL_OPTIONS\.map\(\(\[id,name\]\)=>\(\{id,name\}\)\)/);
  assert.match(html, /expertiseChoices\.some\(id=>!ROGUE_EXPERTISE_SKILLS_2014\.includes\(id\)\)/);
  assert.match(html, /function rogueChoices\(c=\{\}\)/);
  assert.match(html, /function renderRogueChoices\(c\)/);
  assert.match(html, /expertiseRequired=Number\(c\.level\|\|1\)>=6\?4:2/);
  assert.match(html, /name="rogue_skill_choice_/);
  assert.match(html, /name="rogue_expertise_/);
  assert.match(html, /classSkillProficiencies=rogueSkillChoices/);
  assert.match(html, /classChoices\.rogue=\{version:1,expertise:expertiseChoices,lockedAtLevel:level\}/);
  assert.match(html, /proficientSkills\.has\(id\)/);
  assert.match(html, /previousRogue\.classSkills\.length===4/);
  assert.match(html, /previousRogue\.expertise\.some\(id=>!expertiseChoices\.includes\(id\)\)/);
  assert.match(html, /rogueChoicesMismatch/);
  assert.match(html, /target='#rogueChoicePanel'/);
});

test('2014 Rogue Uncanny Dodge opens a defender-only attack reaction modal', () => {
  assert.match(html, /function pollRogueUncannyDodge\(/);
  assert.match(html, /function renderRogueUncannyDialog\(/);
  assert.match(html, /s02_get_pending_uncanny_dodge_2014/);
  assert.match(html, /s02_resolve_uncanny_dodge_2014/);
  assert.match(html, /data-rogue-uncanny-decision="use"/);
  assert.match(html, /data-rogue-uncanny-decision="pass"/);
  assert.match(html, /Görebildiğin bir saldırganın saldırısı sana isabet ettiğinde tepki harcayarak o saldırının hasarını yarıya indirirsin/);
  assert.match(html, /if\(c\.class==='Rogue'&&c\.level>=5\)passive\.push\('Sezgisel Kaçınma:/);
  assert.match(html, /stopPolling\(\);void pollMonkDeflectMissiles\(\);void pollMonkSlowFall\(\);void pollRogueUncannyDodge\(\);void pollRogueBlindsense\(\);void pollPendingDeflectAttackReceipts\(\);poller=setInterval\(\(\)=>\{loadSnapshot\(false\)\.then\(\(\)=>\{pollMonkDeflectMissiles\(\);pollMonkSlowFall\(\);pollRogueUncannyDodge\(\);pollRogueBlindsense\(\);pollPendingDeflectAttackReceipts\(\);\}\)/);
});

test('2014 Rogue Reliable Talent is displayed as a passive level-11 feature', () => {
  assert.match(html, /c\.class==='Rogue'&&c\.level>=11\)passive\.push\('Güvenilir Yetenek: Yetkin olduğun beceri kontrolünde D20 sonucu 9 veya düşükse 10 kabul edilir\.'/);
  assert.match(html, /"11":\["Güvenilir Yetenek","Gizli Saldırı \(6d6\)"\]/);
});

test('2014 Rogue Blindsense privately polls nearby hidden and invisible targets', () => {
  assert.match(html, /function pollRogueBlindsense\(/);
  assert.match(html, /s02_get_rogue_blindsense_2014/);
  assert.match(html, /Kör Duyu: Yakınında gizlenmiş veya görünmez bir yaratık algıladın/);
  assert.match(html, /pollRogueBlindsense\(\);void pollPendingDeflectAttackReceipts\(\)/);
});

test('2014 Rogue Blindsense and Elusive display their level-gated passive descriptions', () => {
  assert.match(html, /c\.class==='Rogue'&&c\.level>=14\)passive\.push\('Kör Duyu: İşitebildiğin sürece 10 fit içindeki gizlenmiş veya görünmez yaratıkların konumunu fark edersin\.'/);
  assert.match(html, /c\.class==='Rogue'&&c\.level>=18\)passive\.push\('Ele Geçirilemez: Aciz durumda değilken sana karşı yapılan saldırı zarları avantaj kazanamaz\.'/);
});

test('2014 Rogue Stroke of Luck is offered for failed ability checks and missed weapon attacks at level 20', () => {
  assert.match(html, /c\.class==='Rogue'&&c\.level>=20\)passive\.push\('Şans Darbesi: Kısa veya uzun dinlenmede bir kez/);
  assert.match(html, /function useRogueStrokeOfLuck\(/);
  assert.match(html, /s02_rogue_stroke_of_luck_2014/);
  assert.match(html, /data-rogue-stroke-ability/);
  assert.match(html, /data-rogue-stroke-attack/);
  assert.match(html, /kind==='kontrol'/);
  assert.match(html, /viewerClass==='Rogue'&&Number\(viewer\.level\|\|0\)>=20/);
  assert.match(html, /const offerStrokeBeforeApply=!options\.applyOnly&&stored\.result\?\.hit===false/);
  assert.match(html, /Saldırı ıskaladı\. Şans Darbesi kullanabilir veya ıskayı olduğu gibi kaydedebilirsin/);
  assert.match(html, /const applyOnly=attackButton\.hasAttribute\('data-apply-weapon-attack'\)/);
  assert.match(html, /strokeOfLuckUsed:true/);
  assert.match(html, /stroke_of_luck_applied:true/);
});

test('2014 Rogue Slippery Mind is displayed as a passive level-15 Wisdom save feature', () => {
  assert.match(html, /c\.class==='Rogue'&&c\.level>=15\)passive\.push\('Kaygan Zihin: Bilgelik kurtarışlarında yeterlilik kazanırsın\.'/);
  assert.match(html, /"15":\["Kaygan Zihin","Gizli Saldırı \(8d6\)"\]/);
});

test('2014 Barbarian Rage UI shows level-based uses, benefits and heavy-armor limitation', () => {
  assert.match(html, /if\(c\.class==='Barbarian'&&lv>=1\)add\('rage'/);
  assert.match(html, /if\(a\.id==='rage'\)/);
  assert.match(html, /lv>=20\?null:lv>=17\?6:lv>=12\?5:lv>=6\?4:lv>=3\?3:2/);
  assert.match(html, /lv>=16\?4:lv>=9\?3:2/);
  assert.match(html, /normalizeArmorType\(inventoryDefinition\(item\)\.armorType\)==='heavy'/);
  assert.match(html, /const rageBenefits=heavyArmorWorn/);
  assert.match(html, /Ağır zırh nedeniyle Kuvvet avantajı, ek hasar ve ezici\/delici\/kesici direnci yok/);
  assert.match(html, /Kuvvet kontrolleri\/kurtarmaları avantajlı · Güç tabanlı yakın dövüş hasarı/);
  assert.doesNotMatch(html, /disabled\|\|cannotStart/);
  assert.match(html, /Öfkeyi Bitir/);
  assert.match(html, /const noUses= !rageActive && rageMax!==null && currentUses===0/);
  assert.match(html, /Güç tabanlı yakın dövüş hasarı/);
  assert.match(html, /Kuvvet kontrolleri\/kurtarmaları avantajlı/);
  assert.match(html, /Ezici\/delici\/kesici direnci/);
  assert.match(html, /Büyü yapabiliyorsam Öfkeliyken büyü yapamam veya onlara konsantre olamam/);
  assert.match(html, /15\. seviye Kalıcı Öfke/);
});

test('class feature controls render inside the visible character action panel', () => {
  assert.match(html, /const classFeaturesHtml=\x60<div class="tool-section"><h4>Sınıfa özel kullanılabilir özellikler/);
  assert.match(html, /<div class="tool-chip-grid">\$\{classActions\}/);
});


test('Barbarian Rage UI uses its signed class-feature receipt handler', () => {
  assert.match(html, /data-class-feature="barbarian_rage"/);
  assert.match(html, /data-rage-action="\$\{rageActive\?'end':'start'\}"/);
  assert.match(html, /app\.querySelectorAll\('\[data-class-feature="barbarian_rage"\]'\)/);
  assert.match(html, /s02_roll_gm_barbarian_rage_v1/);
  assert.match(html, /feature_key:'barbarian_rage'/);
  assert.match(html, /gm-v5-runtime/);
});


test('2014 Monk Patient Defense uses one Ki and the bonus action through the authoritative S-02 owner', () => {
  assert.ok(html.includes("if(c.class==='Monk'&&lv>=2){add('flurry'"));
  assert.ok(html.includes("add('patient_defense','Savunmaya Geç'"));
  assert.ok(!html.includes("if(['patient_defense','step_wind','flurry','sneak_attack'].includes(a.id))return ''"));
  assert.ok(html.includes('data-class-feature="monk_patient_defense"'));
  assert.ok(html.includes('Sabırlı Savunma'));
  assert.ok(html.includes('Ki: ${kiCurrent}/${kiMax}'));
  assert.ok(html.includes('s02_monk_patient_defense_v1'));
  assert.ok(html.includes('function useMonkPatientDefense(button)'));
  assert.ok(html.includes("app.querySelectorAll('[data-class-feature=\"monk_patient_defense\"]')"));
  assert.ok(html.includes("patient_defense:'bonus'"));
  assert.ok(html.includes('dodgeActionUsedTurns.add(usedKey)'));
});

test('2014 Monk Stillness of Mind removes one selected condition using an action and no Ki', () => {
  assert.match(html, /if\(c\.class==='Monk'&&lv>=7\)add\('stillness_of_mind'/);
  assert.match(html, /if\(a\.id==='stillness_of_mind'\)/);
  assert.match(html, /data-class-feature="monk_stillness_of_mind"/);
  assert.match(html, /data-stillness-condition="\$\{condition\}"/);
  assert.match(html, /data-turn-resource="action"/);
  assert.match(html, /Eylem · 7\. seviye Keşiş · Ki harcanmaz/);
  assert.match(html, /function useMonkStillnessOfMind\(button\)/);
  assert.match(html, /s02_monk_stillness_of_mind_v1/);
  assert.match(html, /state\.action_used===true/);
  assert.match(html, /app\.querySelectorAll\('\[data-class-feature="monk_stillness_of_mind"\]'\)/);
  assert.match(html, /app\.querySelectorAll\('\[data-turn-resource="action"\]'\)/);
});

test('2014 Evasion is exposed as a passive feature for level-7 Monk and Rogue', () => {
  assert.ok(html.includes("if((c.class==='Monk'||c.class==='Rogue')&&lv>=7)add('evasion','Sıyrılma'"));
  assert.ok(html.includes("reckless_attack:'none',stillness_of_mind:'action',evasion:'none'"));
  assert.ok(html.includes("if(a.id==='evasion')return '<div class=\"class-feature-combat-note\"><strong>Sıyrılma</strong>"));
  assert.ok(html.includes('Aciz durumundayken çalışmaz. Pasif özelliktir; eylem, bonus eylem, tepki veya kaynak harcamaz.'));
});

test('2014 Monk Perfect Self describes the automatic initiative Ki recovery at level 20', () => {
  assert.match(html, /c\.class==='Monk'&&c\.level>=20/);
  assert.match(html, /Kusursuz Ruh: İnisiyatif attığında İçsel Enerjin 0 ise 4 İçsel Enerji kazanırsın\./);
});

test('2014 Monk Diamond Soul exposes a concentration reroll/accept decision before concentration ends', () => {
  assert.match(html, /item\.status==='reroll_available'/);
  assert.match(html, /dataset\.diamondSoulConcentrationDecision/);
  assert.match(html, /Elmas Ruh ile yeniden at · 1 Ki/);
  assert.match(html, /Başarısızlığı kabul et · Odaklanma kırılır/);
  assert.match(html, /s02_monk_diamond_soul_concentration_decide_v1/);
  assert.match(html, /p_use_ki:useKi/);
  assert.match(html, /Elmas Ruh kararını vermeden yeni bir hamle gönderemezsin/);
  assert.match(html, /monkDiamondSoulConcentrationDecisionStorageKey/);
});

test('2014 Monk progression labels match the canonical 5eTürkçe terms for Evasion and Stillness', () => {
  assert.ok(html.includes('"7":["Sıyrılma","Zihnin Durgunluğu"]'));
  assert.ok(html.includes('"2":["Ki","Zırhsız Hareket (+10 ft)"]'));
  assert.ok(html.includes('"5":["Ekstra Saldırı","Sersemleten Darbe"]'));
  assert.ok(html.includes('"20":["Kusursuz Ruh"]'));
  assert.ok(html.includes("add('stunning_strike','Sersemleten Darbe'"));
  assert.ok(html.includes("add('deflect_missiles','Misilleri Saptır'"));
});

test('2014 Monk Purity of Body is shown as a passive level-10 feature', () => {
  assert.ok(html.includes('"10":["Bedenin Saflığı"]'));
  assert.ok(html.includes("if(c.class==='Monk'&&c.level>=10)passive.push('Bedenin Saflığı: Zehir hasarına, zehirlenmeye ve hastalık kaynaklı etkilere bağışıklısın.')"));
});

test('Monk combat panel shows Ki, martial-arts die and disabled planned controls', () => {
  assert.match(html, /function renderClassCombatResourcePanel\(c\)/);
  assert.match(html, /class-combat-resource-panel--monk/);
  assert.match(html, /İçsel Enerji \(Ki\)/);
  assert.match(html, /Ki kurtarma DC/);
  assert.match(html, /Dövüş Sanatları zarı/);
  assert.match(html, /if\(a\.id==='flurry'\)\{/);
  assert.match(html, /if\(a\.id==='step_wind'\)\{/);
  assert.match(html, /class-feature-combat-note/);
  assert.match(html, /Menzilli silah saldırısına isabet edildiğinde tepki penceresi otomatik açılır/);
  assert.doesNotMatch(html, /plannedClassFeatureButton\('Mermileri Saptır'/);
  assert.match(html, /if\(a\.id==='stunning_strike'\)\{/);
  assert.match(html, /class-feature-placeholder/);
  assert.match(html, /data-feature-status="planned"/);
  assert.match(html, /<button type="button" class="tool-chip class-feature-placeholder" disabled aria-disabled="true"/);
});

test('2014 Barbarian Reckless Attack is a free, once-per-turn server-authoritative declaration', () => {
  assert.match(html, /if\(c\.class==='Barbarian'&&lv>=2\)add\('reckless_attack'/);
  assert.match(html, /data-class-feature="barbarian_reckless_attack"/);
  assert.match(html, /function useBarbarianRecklessAttack\(button\)/);
  assert.match(html, /s02_barbarian_reckless_attack_v1/);
  assert.match(html, /s02_get_player_turn_state_v1/);
  assert.match(html, /state\.attack_action_made===true/);
  assert.match(html, /state\.attack_action_attacks_remaining/);
  assert.match(html, /Eylem harcamaz/);
  assert.match(html, /sonraki turun başlayana kadar sana karşı yapılan saldırılar da avantaj kazanır/);
  assert.match(html, /app\.querySelectorAll\('\[data-class-feature="barbarian_reckless_attack"\]'\)/);
  assert.match(html, /data-class-feature="barbarian_rage"/);
  assert.match(html, /s02_roll_gm_barbarian_rage_v1/);
});

test('Bard combat panel exposes server-tracked Inspiration and playable College of Lore actions', () => {
  assert.match(html, /class-combat-resource-panel--bard/);
  assert.match(html, /Ozan İlhamı/);
  assert.match(html, /Esin zarı/);
  assert.match(html, /Kısa veya uzun dinlenmede yenilenir/);
  assert.match(html, /state\.current/);
  assert.match(html, /classResourcePipsHtml\(current,maximum\)/);
  assert.match(html, /data-class-feature="bardic_inspiration"/);
  assert.match(html, /function useBardicInspiration\(button\)/);
  assert.match(html, /s02_bardic_inspiration_grant_v1/);
  assert.match(html, /data-class-feature="bard_cutting_words"/);
  assert.match(html, /function useBardCuttingWords\(button\)/);
  assert.match(html, /s02_bard_pending_rolls_v1/);
  assert.match(html, /data-class-feature="bard_countercharm"/);
  assert.match(html, /function useBardCountercharm\(button\)/);
  assert.match(html, /s02_bard_countercharm_v1/);
  assert.doesNotMatch(html, /plannedClassFeatureButton\('Ozan İlhamı'/);
  assert.doesNotMatch(html, /plannedClassFeatureButton\('Keskin Sözler'/);
  assert.doesNotMatch(html, /plannedClassFeatureButton\('Karşı Cazibe'/);
});

test('Valor Combat Inspiration is offered before weapon damage reaches Combat Owner', () => {
  assert.match(html, /s02_bard_combat_inspiration_available_v1/);
  assert.match(html, /s02_bard_combat_inspiration_v1/);
  assert.match(html, /p_use_kind:'weapon_damage'/);
  const start=html.indexOf("async function rollWeaponAttackRequest");
  const end=html.indexOf("function renderRollRequestCard",start);
  const flow=html.slice(start,end);
  assert.ok(flow.indexOf("offerValorCombatInspirationForDamage(request,stored)")<flow.indexOf("applyWeaponAttackReceipt(request,stored)"));
});

test('2014 Monk Flurry of Blows selects two targets and uses the authoritative two-strike receipt', () => {
  assert.match(html, /data-class-feature="monk_flurry"/);
  assert.match(html, /data-flurry-target-one/);
  assert.match(html, /data-flurry-target-two/);
  assert.match(html, /function useMonkFlurry\(button\)/);
  assert.match(html, /s02_monk_flurry_v1/);
  assert.match(html, /attack_action_attacks_remaining/);
  assert.match(html, /applyWeaponAttackReceipt\(\{key:attackKey\},weaponStored\)/);
  assert.match(html, /monk-flurry:/);
  assert.match(html, /İki hedef aynı yaratık olabilir/);
  assert.match(html, /app\.querySelectorAll\('\[data-class-feature="monk_flurry"\]'\)/);
  assert.match(html, /unavailable=!targets\.length\|\|kiCurrent<1\|\|disabled/);
  assert.match(html, /Saldırı eylemindeki bütün saldırılarını tamamladıktan sonra/);
});

test('Stunned STR/DEX saves display an automatic failure without a d20 result', () => {
  assert.match(html, /result\?\.auto_fail===true/);
  assert.match(html, /OTOMATİK BAŞARISIZ/);
  assert.match(html, /zar atılmadan başarısız olur/);
});

test('2014 Monk Stunning Strike attaches only to verified melee hits and each Flurry hit', () => {
  assert.match(html, /data-monk-stunning-strike/);
  assert.ok(html.includes('function useMonkStunningStrike(button)'));
  assert.match(html, /s02_monk_stunning_strike_v1/);
  assert.match(html, /melee_weapon_attack/);
  assert.match(html, /monk_flurry_attacks/);
  assert.match(html, /stun_source_turn_id|turn_id/);
  assert.match(html, /save_dc/);
  assert.ok(html.includes('Keşişin bir sonraki turunun sonuna kadar sürer'));
  assert.ok(!html.includes("plannedClassFeatureButton('Sersemletici Vuruş'"));
});

test('2014 Monk Step of the Wind binds Dash, Disengage and doubled jump limits to the S-02 owner', () => {
  assert.match(html, /data-class-feature="monk_step_wind"/);
  assert.match(html, /data-step-wind-option="dash"/);
  assert.match(html, /data-step-wind-option="disengage"/);
  assert.match(html, /function useMonkStepOfTheWind\(button\)/);
  assert.match(html, /s02_monk_step_of_the_wind_v1/);
  assert.match(html, /jump_distance_multiplier/);
  assert.match(html, /jump_long_running_start_ft/);
  assert.match(html, /jump_high_running_start_ft/);
  assert.match(html, /step_of_the_wind_used/);
  assert.match(html, /disengage_active/);
  assert.match(html, /movement_remaining_ft/);
  assert.match(html, /gm_s02_monk_step_of_the_wind_2014/);
  assert.match(html, /app\.querySelectorAll\('\[data-class-feature="monk_step_wind"\]'\)/);
  assert.match(html, /Sıçrama: 2×/);
  assert.match(html, /Harita motorunda engel üzerinden atlama henüz ayrı bir hareket komutu değil/);
  assert.match(html, /const longRunning=strength\*2,longStanding=strength;/);
  assert.match(html, /const highBase=Math\.max\(0,3\+strengthMod\),highRunning=highBase\*2,highStanding=highBase;/);
});
  
test('game interactions use GM Masası in-app dialogs instead of browser-native prompts', () => {
  assert.match(html, /function gmAppDialog\(/);
  assert.match(html, /dialog\.showModal\(\)/);
  assert.match(html, /function gmConfirm\(/);
  assert.match(html, /function gmPrompt\(/);
  assert.match(html, /function gmAlert\(/);
  assert.doesNotMatch(html, /window\.(?:alert|confirm|prompt)\s*\(/);
});

test('2014 Monk Deflect Missiles opens a GM Masası reaction modal on the defender screen', () => {
  assert.match(html, /function pollMonkDeflectMissiles\(/);
  assert.match(html, /function renderMonkDeflectDialog\(/);
  assert.match(html, /s02_get_pending_deflect_missiles_2014/);
  assert.match(html, /s02_resolve_deflect_missiles_2014/);
  assert.match(html, /data-monk-deflect-decision="deflect"/);
  assert.match(html, /data-monk-deflect-decision="catch"/);
  assert.match(html, /data-monk-deflect-decision="throw"/);
  assert.match(html, /1d10 \+ Çeviklik değiştiricin \+ Keşiş seviyen/);
  assert.match(html, /class-feature-combat-note/);
  assert.doesNotMatch(html, /plannedClassFeatureButton\('Mermileri Saptır'/);
  assert.doesNotMatch(html, /window\.(?:alert|confirm|prompt)\s*\(/);
});

test('weapon receipt apply keeps ranged hits pending until the target Monk resolves the reaction', () => {
  assert.match(html, /pendingReaction=body\?\.status==='pending_reaction'/);
  assert.match(html, /status:'pending_reaction'/);
  assert.match(html, /Hedef Keşiş reaksiyonunu seçiyor; hasar beklemede/);
});

  
test('GM V5 effect panel can tag an explicit NPC ranged-weapon hit for Deflect Missiles', () => {
  assert.match(html, /data-v5-effect-source/);
  assert.match(html, /data-v5-effect-ranged/);
  assert.match(html, /data-v5-effect-missile-name/);
  assert.match(html, /data-v5-effect-missile-catchable/);
  assert.ok(html.includes('effect.missile_context={'));
  assert.ok(html.includes('effect.source_actor_id=sourceActorId'));
  assert.ok(html.includes('magical:effectMagical.checked===true'));
  assert.ok(html.includes("Mermileri Saptır penceresi için saldıran NPC/savaşçıyı seçmelisin."));
});

test('GM Deflect Missiles return-throw UI requires the caught missile damage die', () => {
  assert.match(html, /data-v5-effect-missile-damage-formula/);
  assert.match(html, /missileDamageFormula=String\(effectMissileDamageFormula\.value/);
  assert.match(html, /Yakalanabilir mermi için hasar zarını girmelisin/);
  assert.match(html, /damage_dice_formula:missileDamageFormula/);
});


test('2014 Fighter Action Surge grants one server-authoritative extra action without resetting the normal action', () => {
  assert.match(html, /if\(c\.class==='Fighter'&&lv>=2\)add\('action_surge'/);
  assert.match(html, /if\(a\.id==='action_surge'\)/);
  assert.match(html, /data-class-feature="fighter_action_surge"/);
  assert.match(html, /s02_fighter_action_surge_v1/);
  assert.match(html, /s02_get_player_turn_state_v1/);
  assert.match(html, /fighterActionSurgeAvailable/);
  assert.match(html, /fighterActionSurgeUsedTurnId/);
  assert.match(html, /use\.fighterActionSurge=true/);
  assert.match(html, /max=lv>=17\?2:1/);
  assert.match(html, /kısa veya uzun dinlenmede yenilenir/);
});

test('2014 Bard Song of Rest is opted into before the first party member applies a unanimous short rest', () => {
  assert.match(html, /function bardSongOfRestStorageKey\(\)/);
  assert.match(html, /function useBardSongOfRest\(button\)/);
  assert.match(html, /data-party-rest-song=/);
  assert.match(html, /s02_bard_song_of_rest_perform_v1/);
  assert.match(html, /p_rest_request_id:restRequestId/);
  assert.match(html, /request\.kind==='short'/);
  assert.match(html, /request\.applied\.length===0/);
  assert.match(html, /Dinlenme Şarkısı çal ·/);
  assert.match(html, /app\.querySelectorAll\('\[data-party-rest-song\]'\)/);
  assert.match(html, /S02_BARD_SONG_OF_REST_TOO_LATE/);
  assert.match(html, /data-party-rest-song-unavailable/);
  assert.match(html, /S02_BARD_SONG_OF_REST_ALREADY_PERFORMED/);
  assert.match(html, /Can Zarı harcayan her müttefik ek/);
  assert.ok(html.indexOf('data-party-rest-song=') < html.indexOf('data-party-rest-apply='),
    'the Bard performance must be offered before the individual rest-apply action');
});


test('2014 College of Lore Bonus Proficiencies are selectable by the player and await GM approval', () => {
  assert.match(html, /data-bard-choice-card="lore"/);
  assert.match(html, /data-bard-lore-skill=/);
  assert.match(html, /data-bard-lore-submit/);
  assert.match(html, /function useBardLoreBonusSkills\(button\)/);
  assert.match(html, /s02_bard_lore_set_bonus_skills_v1/);
  assert.match(html, /p_skill_keys:skills/);
  assert.match(html, /Üç Bonus Uzmanlık seçimin GM onayına gönderildi/);
  assert.match(html, /Bonus Uzmanlıklar/);
  assert.match(html, /app\.querySelectorAll\('\[data-bard-lore-submit\]'\)/);
});

test('2014 Bard Expertise lets players select two or four proficient skills and the GM review pre-fills ranks', () => {
  assert.match(html, /data-bard-choice-card="expertise"/);
  assert.match(html, /data-bard-expertise-skill=/);
  assert.match(html, /data-bard-expertise-submit/);
  assert.match(html, /expertiseLimit=lv>=10\?4:2/);
  assert.match(html, /function useBardExpertiseChoices\(button\)/);
  assert.match(html, /s02_bard_expertise_set_choices_v1/);
  assert.match(html, /p_skill_keys:skills/);
  assert.match(html, /S02_BARD_EXPERTISE_PRIOR_CHOICES_MUST_BE_KEPT/);
  assert.match(html, /j\.approved_sheet\?\.s02SkillRanks/);
  assert.match(html, /reviewedCharacter\.bardLoreBonusSkills/);
  assert.match(html, /reviewedCharacter\.bardExpertiseSkills/);
  assert.match(html, /JSON\.stringify\(ranks,null,2\)/);
  assert.match(html, /app\.querySelectorAll\('\[data-bard-expertise-submit\]'\)/);
});

test('Bard class feature labels match the 2014 Kanguen/5eTürkçe class catalog', () => {
  assert.match(html, /Ozan İlhamı/);
  assert.match(html, /Savaş İlhamı/);
  assert.match(html, /Karşı Cazibe/);
  assert.match(html, /Bilgi Koleji/);
  assert.match(html, /Cesaret Koleji/);
  assert.match(html, /Dinlenme Şarkısı/);
  assert.match(html, /Fazladan Büyülü Sırlar/);
  assert.match(html, /Emsalsiz Beceri/);
  assert.doesNotMatch(html, /Ozan Esini|Savaş Esini|Karşı Ezgi|İlim Koleji|Yiğitlik Koleji|Şifa Ezgisi/);
});


test('2014 Fighter Fighting Style choices require GM approval and bind server-authoritative mechanics', () => {
  assert.match(html, /function fighterStyleLevel2014\(c\)/);
  assert.match(html, /fighterFightingStylesApproved/);
  assert.match(html, /data-fighter-fighting-style=/);
  assert.match(html, /data-fighter-fighting-style-submit/);
  assert.match(html, /s02_fighter_set_fighting_styles_v1/);
  assert.match(html, /pending_gm_approval/);
  assert.match(html, /SAVAŞÇI · 2014 DÖVÜŞ TARZI/);
  assert.match(html, /Büyük Silah Dövüşü/);
  assert.match(html, /Çift Silahla Dövüş/);
  assert.match(html, /id:'protection',label:'Koruma'/);
  assert.match(html, /data-fighter-protection/);
  assert.match(html, /useFighterProtection\(button\)/);
  assert.match(html, /s02_fighter_protection_incoming_attacks_v1/);
  assert.match(html, /s02_fighter_protection_v1/);
  assert.match(html, /tepkiyi saldırı GM tarafından çözülmeden kullan/);
  assert.match(html, /Seçim, GM karakter sayfasını onaylayana kadar/);
  assert.match(html, /JSON\.stringify\(c\?\.fighterFightingStylesApproved\|\|\[\]\)/);
  assert.match(html, /useFighterFightingStyleChoices\(button\)/);
  assert.match(html, /app\.querySelectorAll\('\[data-fighter-fighting-style-submit\]'\)/);
});
