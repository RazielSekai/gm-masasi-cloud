# 2014 Birinci Seviye Büyüler: Tam Erişim Denetimi

**Sürüm:** 1.0.0  
**Başlangıç commit'i:** `f932f085fdd7576c2087dd11c625b6944278330d`  
**Dal:** `research/level-01-access-audit`  
**Kurallar:** D&D 5e 2014 only  
**Durum:** Araştırma denetimi, kanonik erişim kaydı değil.

## Sonuç özeti

- Envanter: **72/72**.
- Doğrudan sınıf listesi rotası: **165**.
- Özellik kaynaklı erişim rotası: **486**.
- Kanguen subclass hint: **56/56** ayrı sonuç kaydı.
- Sonuç dağılımı: **56/56 Kanguen alt sınıf ipucu, tanımlı araştırma kapsamındaki erişim rotasıyla eşleşti**; bu sayı basılı kaynak spot-check'inin tamamlandığı anlamına gelmez.
- **Kaynak provenansı:** 5 büyüde Kanguen XGE locatory ile yayınevinin D&D Beyond Legacy EEPC atfı çakışıyor; matris Kanguen kaydını korur ve beşini de baskı spot-check'i için açık bırakır.
- Ritüel etiketli büyü: **12**.
- Kanonik `access[]` üretilmedi; spell schema ve 43 cantrip kaydı değiştirilmedi.

## Kapsam ve kanıt standardı

72 büyü Kanguen 5eTürkçe 1.44.0 PHB/XGE ilk seviye filtrelemesidir. Kanguen subclass alanları tek başına kanıt sayılmadı; her ipucu ilgili kaynak subclass/domain/oath/expanded-list tablosuyla karşılaştırıldı. Direct class-list erişimleri PHB list appendix ve XGE spell-entry locators ile, spellcasting başlangıç seviyesi PHB sınıf kurallarıyla çaprazlandı. SRD 5.1 eşleşmesi feature access kanıtı olarak kullanılmadı.

Kaynaklar: PHB 2014, XGE 2017, SCAG 2015, DMG 2014, Volo's Guide to Monsters, Elemental Evil Player's Companion, Mordenkainen's Tome of Foes, Tasha's Cauldron of Everything ve Eberron: Rising from the Last War. Artificer listesi yalnızca Artificer Initiate için ayrı kimlik. Ravnica, Strixhaven, Dragonlance, UA ve 2024/5.5e dışarıda.

**Kaynak erişimi sınırı:** Her doğrulanmış rota kitap/sayfa bilgisi taşır. Bazı ücretli/orijinal lisanslı baskılar oturumda doğrudan görüntülenemedi; aranabilir kaynak kopyaları, D&D Beyond Legacy/errata/Sage Advice metinleri kullanıldı. Kanonikleştirmeden önce orijinal baskı spot-check'i gerekir.

## Doğrudan class list ve büyü yapmaya başlama seviyesi

| Sınıf | 1. seviye spellcasting başlangıcı | Normal erişim | Yetenek | PHB |
|---|---:|---|---|---:|
| Bard | 1 | Bilinen | Charisma | 54 |
| Cleric | 1 | Hazırlanan | Wisdom | 58 |
| Druid | 1 | Hazırlanan | Wisdom | 66 |
| Paladin | 2 | Hazırlanan | Charisma | 84 |
| Ranger | 2 | Bilinen | Wisdom | 90 |
| Sorcerer | 1 | Bilinen | Charisma | 101 |
| Warlock | 1 | Pact Magic / Bilinen | Charisma | 107 |
| Wizard | 1 | Spellbook, ardından hazırlama | Intelligence | 114 |

PHB spell-list appendix pp.207–210. Paladin ve Ranger'da 1. seviye spell list membership bulunması, 1. sınıf seviyesinde büyü yapabildikleri anlamına gelmez; ikisi de 2. sınıf seviyesinde spellcasting kazanır.

## Özellik davranışları

### Cleric Domain ve Paladin Oath
Domain/Oath büyüleri her zaman hazırlanmıştır, normal hazırlanmış büyü limitine sayılmaz; temel listede olmasalar da sahibi Cleric/Paladin büyüsü kabul edilir. Cleric tabloları: Nature PHB 61, Grave XGE 19, Life PHB 60, Light PHB 60, Trickery PHB 62, Knowledge PHB 59, Arcana SCAG 125, Death DMG 96, Tempest PHB 62, Forge XGE 18, War PHB 63. Paladin tabloları: Conquest XGE 37, Vengeance PHB 88, Crown SCAG 132, Ancients PHB 86, Oathbreaker DMG 97, Devotion PHB 85, Redemption XGE 38. DMG Death Domain ve Oathbreaker opsiyonel subclass seçenekleridir.

### Warlock Expanded Spell List
Fiend PHB 109, Archfey PHB 108, Great Old One PHB 110, Celestial XGE 54, Undying SCAG 139, Hexblade XGE 55–56. Patron listeleri Warlock spell list'ini genişletir, otomatik öğrenme/hazırlama yapmaz. Warlock olarak öğrenilirse known limitine dahil olur.

### Ranger additional known
Gloom Stalker XGE 42 Disguise Self; Horizon Walker XGE 42 ve Monster Slayer XGE 43 Protection from Evil and Good. Ranger 3'te ek Ranger büyüsü verir, bilinen büyü sınırına sayılmaz. Ranger normal spellcasting 2'de açılır.

### Divine Soul
Divine Magic XGE 50, Sorcerer büyüsü öğrenme/değiştirmede Cleric list seçimine izin verir; sonuç Sorcerer büyüsüdür ve normal known limitine sayılır. Affinity tablosundan yalnızca bir ek büyü: chaos Bane, lawful Bless, good Cure Wounds, evil Inflict Wounds, neutrality Protection from Evil and Good. Ek büyü known limitine sayılmaz.

### Eldritch Knight / Arcane Trickster
Eldritch Knight PHB 75 / Fighter 3: Wizard listesinden 3 birinci seviye büyü, ikisi Abjuration/Evocation, biri unrestricted. Arcane Trickster PHB 98 / Rogue 3: 3 Wizard büyüsü, ikisi Enchantment/Illusion, biri unrestricted. Sonuç büyü sınıfı Wizard, yetenek Intelligence; 2+1 filtreleri ayrı gruplardır.

### Bard
Magical Secrets PHB 54 / Bard 10: herhangi sınıf listesinden iki büyü; Bard büyüsüne dönüşür ve known limitine dahil olur. Lore Bard Additional Magical Secrets PHB 55 / Bard 6: iki büyü, Bard büyüsü olur ama known limitine dahil olmaz.

### Irksal erişim
- Drow Magic PHB 24: Faerie Fire character level 3; Charisma; long-rest recharge, PHB Errata.
- Infernal Legacy PHB 43: Hellish Rebuke character level 3; **2. seviye cast**; Charisma; long-rest recharge, PHB Errata.
- Firbolg Magic Volo 107: Detect Magic ve Disguise Self; Wisdom; ayrı kullanım, kısa/uzun dinlenme yenilemesi.
- Fire Genasi Reach to the Blaze EEPC 8: Burning Hands character level 3; 1. seviye cast; Constitution; long-rest recharge.
- Githzerai Psionics MToF (2018) p.11: Shield character level 3; Wisdom; long-rest recharge. MPMM metniyle değiştirilmedi.

### Feat ve ritüel kitapları
- Magic Initiate PHB 168: Bard/Cleric/Druid/Sorcerer/Warlock/Wizard listelerinden birini seçer; bir 1. seviye büyü iki cantrip ile aynı listeden gelir. En düşük seviyede long-rest başına ücretsiz atım. Sage Advice: slot kullanımı yalnızca seçilen sınıf karakterin sınıflarından biriyse; Wizard kendi listesi seçimini spellbook'a alabilir.
- Ritual Caster PHB 169: INT veya WIS 13+; altı sınıf listesinden biri ve aynı listeden iki 1. seviye ritüel; ayrı ritual book ve ritual-only. Sonuç class identity açıkça verilmediği için unresolved.
- Book of Ancient Secrets PHB 110: Warlock 3 ve Pact of Tome; farklı class listelerden de seçilebilen iki 1. seviye ritüel; ritual-only. Spell identity ve ability unresolved.
- Fey Touched TCoE 79: Divination veya Enchantment okulundan bir 1. seviye büyü; source metni class-list şartı koymaz. Long-rest başına bir ücretsiz cast ve uygun spell-slot cast; feat'in artırdığı yetenek.
- Shadow Touched TCoE 80: Illusion veya Necromancy okulundan bir 1. seviye büyü; aynı kullanım yapısı, class-list şartı yok.
- Artificer Initiate TCoE 79 ve Artificer list p.13: ayrı Artificer listeden bir 1. seviye büyü; Intelligence; long-rest başına ücretsiz cast ve ayrıca mevcut herhangi spell slotlarıyla atım. Ücretsiz kullanım sınırı slot atımlarını sınırlamaz; Artificer Wizard'a alias değildir; spell identity unresolved.
- Aberrant Dragonmark ERLW 52: Sorcerer listesinden bir 1. seviye büyü; Constitution; mark üzerinden kısa veya uzun dinlenme başına bir atım. Kaynak açıkça slot route/result class identity vermediğinden eklenmedi.

## 72 büyünün tamamının erişim özeti

| Büyü | Direct class list | Feature routes | Ritüel | Hint |
|---|---|---|---:|---:|
| Absorb Elements (`absorb_elements`) | Druid, Ranger, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.artificer_initiate_2014; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Alarm (`alarm`) | Ranger, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.artificer_initiate_2014; feat.magic_initiate_2014; feat.ritual_caster_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.book_of_ancient_secrets; wizard.spellbook.level_1 | Evet | 0 |
| Animal Friendship (`animal_friendship`) | Bard, Druid, Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.nature_domain.domain_spells; feat.fey_touched; feat.magic_initiate_2014 | Hayır | 1 |
| Armor of Agathys (`armor_of_agathys`) | Warlock | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; paladin.conquest.oath_spells | Hayır | 1 |
| Arms of Hadar (`arms_of_hadar`) | Warlock | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014 | Hayır | 0 |
| Bane (`bane`) | Bard, Cleric | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.grave_domain.domain_spells; feat.fey_touched; feat.magic_initiate_2014; paladin.vengeance.oath_spells; sorcerer.divine_soul.affinity_chaos; sorcerer.divine_soul.divine_magic | Hayır | 3 |
| Beast Bond (`beast_bond`) | Druid, Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.fey_touched; feat.magic_initiate_2014 | Hayır | 0 |
| Bless (`bless`) | Cleric, Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.life_domain.domain_spells; feat.fey_touched; feat.magic_initiate_2014; sorcerer.divine_soul.affinity_lawful; sorcerer.divine_soul.divine_magic | Hayır | 2 |
| Burning Hands (`burning_hands`) | Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.light_domain.domain_spells; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; race.fire_genasi.reach_to_the_blaze.burning_hands; rogue.arcane_trickster.initial_spells; warlock.fiend.expanded_spell_list; wizard.spellbook.level_1 | Hayır | 2 |
| Catapult (`catapult`) | Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.artificer_initiate_2014; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Cause Fear (`cause_fear`) | Warlock, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; feat.shadow_touched; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Ceremony (`ceremony`) | Cleric, Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; feat.ritual_caster_2014; sorcerer.divine_soul.divine_magic; warlock.book_of_ancient_secrets | Evet | 0 |
| Chaos Bolt (`chaos_bolt`) | Sorcerer | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.magic_initiate_2014 | Hayır | 0 |
| Charm Person (`charm_person`) | Bard, Druid, Sorcerer, Warlock, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.trickery_domain.domain_spells; feat.aberrant_dragonmark; feat.fey_touched; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 1 |
| Chromatic Orb (`chromatic_orb`) | Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Color Spray (`color_spray`) | Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.magic_initiate_2014; feat.shadow_touched; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Command (`command`) | Cleric, Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.knowledge_domain.domain_spells; feat.fey_touched; feat.magic_initiate_2014; paladin.conquest.oath_spells; paladin.crown.oath_spells; sorcerer.divine_soul.divine_magic; warlock.fiend.expanded_spell_list | Hayır | 4 |
| Compelled Duel (`compelled_duel`) | Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.fey_touched; paladin.crown.oath_spells | Hayır | 1 |
| Comprehend Languages (`comprehend_languages`) | Bard, Sorcerer, Warlock, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.fey_touched; feat.magic_initiate_2014; feat.ritual_caster_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.book_of_ancient_secrets; wizard.spellbook.level_1 | Evet | 0 |
| Create or Destroy Water (`create_or_destroy_water`) | Cleric, Druid | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; sorcerer.divine_soul.divine_magic | Hayır | 0 |
| Cure Wounds (`cure_wounds`) | Bard, Cleric, Druid, Paladin, Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.life_domain.domain_spells; feat.artificer_initiate_2014; feat.magic_initiate_2014; sorcerer.divine_soul.affinity_good; sorcerer.divine_soul.divine_magic; warlock.celestial.expanded_spell_list | Hayır | 3 |
| Detect Good and Evil (`detect_good_and_evil`) | Cleric, Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.fey_touched; feat.magic_initiate_2014; sorcerer.divine_soul.divine_magic | Hayır | 0 |
| Detect Magic (`detect_magic`) | Bard, Cleric, Druid, Paladin, Ranger, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.arcana_domain.domain_spells; feat.aberrant_dragonmark; feat.artificer_initiate_2014; feat.fey_touched; feat.magic_initiate_2014; feat.ritual_caster_2014; fighter.eldritch_knight.initial_spells; race.firbolg.firbolg_magic.detect_magic; rogue.arcane_trickster.initial_spells; sorcerer.divine_soul.divine_magic; warlock.book_of_ancient_secrets; wizard.spellbook.level_1 | Evet | 1 |
| Detect Poison and Disease (`detect_poison_and_disease`) | Cleric, Druid, Paladin, Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.fey_touched; feat.magic_initiate_2014; feat.ritual_caster_2014; sorcerer.divine_soul.divine_magic; warlock.book_of_ancient_secrets | Evet | 0 |
| Disguise Self (`disguise_self`) | Bard, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.trickery_domain.domain_spells; feat.aberrant_dragonmark; feat.artificer_initiate_2014; feat.magic_initiate_2014; feat.shadow_touched; fighter.eldritch_knight.initial_spells; race.firbolg.firbolg_magic.disguise_self; ranger.gloom_stalker.additional_known_spell; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 2 |
| Dissonant Whispers (`dissonant_whispers`) | Bard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.fey_touched; feat.magic_initiate_2014; warlock.great_old_one.expanded_spell_list | Hayır | 1 |
| Divine Favor (`divine_favor`) | Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.war_domain.domain_spells | Hayır | 1 |
| Earth Tremor (`earth_tremor`) | Bard, Druid, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Ensnaring Strike (`ensnaring_strike`) | Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; paladin.ancients.oath_spells | Hayır | 1 |
| Entangle (`entangle`) | Druid | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014 | Hayır | 0 |
| Expeditious Retreat (`expeditious_retreat`) | Sorcerer, Warlock, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.artificer_initiate_2014; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Faerie Fire (`faerie_fire`) | Bard, Druid | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.light_domain.domain_spells; feat.artificer_initiate_2014; feat.magic_initiate_2014; race.drow.drow_magic.faerie_fire; warlock.archfey.expanded_spell_list | Hayır | 2 |
| False Life (`false_life`) | Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.death_domain.domain_spells; cleric.grave_domain.domain_spells; feat.aberrant_dragonmark; feat.artificer_initiate_2014; feat.magic_initiate_2014; feat.shadow_touched; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.undying.expanded_spell_list; wizard.spellbook.level_1 | Hayır | 3 |
| Feather Fall (`feather_fall`) | Bard, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.artificer_initiate_2014; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Find Familiar (`find_familiar`) | Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; feat.ritual_caster_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.book_of_ancient_secrets; wizard.spellbook.level_1 | Evet | 0 |
| Fog Cloud (`fog_cloud`) | Druid, Ranger, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.tempest_domain.domain_spells; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 1 |
| Goodberry (`goodberry`) | Druid, Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014 | Hayır | 0 |
| Grease (`grease`) | Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.artificer_initiate_2014; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Guiding Bolt (`guiding_bolt`) | Cleric | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; sorcerer.divine_soul.divine_magic; warlock.celestial.expanded_spell_list | Hayır | 1 |
| Hail of Thorns (`hail_of_thorns`) | Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets | Hayır | 0 |
| Healing Word (`healing_word`) | Bard, Cleric, Druid | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; sorcerer.divine_soul.divine_magic | Hayır | 0 |
| Hellish Rebuke (`hellish_rebuke`) | Warlock | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; paladin.oathbreaker.oath_spells; race.tiefling.infernal_legacy.hellish_rebuke | Hayır | 1 |
| Heroism (`heroism`) | Bard, Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.fey_touched; feat.magic_initiate_2014 | Hayır | 0 |
| Hex (`hex`) | Warlock | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.fey_touched; feat.magic_initiate_2014 | Hayır | 0 |
| Hunter's Mark (`hunter_s_mark`) | Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.fey_touched; paladin.vengeance.oath_spells | Hayır | 1 |
| Ice Knife (`ice_knife`) | Druid, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Identify (`identify`) | Bard, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.forge_domain.domain_spells; cleric.knowledge_domain.domain_spells; feat.artificer_initiate_2014; feat.fey_touched; feat.magic_initiate_2014; feat.ritual_caster_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.book_of_ancient_secrets; wizard.spellbook.level_1 | Evet | 2 |
| Illusory Script (`illusory_script`) | Bard, Warlock, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; feat.ritual_caster_2014; feat.shadow_touched; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.book_of_ancient_secrets; wizard.spellbook.level_1 | Evet | 0 |
| Inflict Wounds (`inflict_wounds`) | Cleric | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; feat.shadow_touched; paladin.oathbreaker.oath_spells; sorcerer.divine_soul.affinity_evil; sorcerer.divine_soul.divine_magic | Hayır | 2 |
| Jump (`jump`) | Druid, Ranger, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.artificer_initiate_2014; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Longstrider (`longstrider`) | Bard, Druid, Ranger, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.artificer_initiate_2014; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Mage Armor (`mage_armor`) | Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Magic Missile (`magic_missile`) | Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.arcana_domain.domain_spells; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 1 |
| Protection from Evil and Good (`protection_from_evil_and_good`) | Cleric, Paladin, Warlock, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; paladin.devotion.oath_spells; ranger.horizon_walker.additional_known_spell; ranger.monster_slayer.additional_known_spell; rogue.arcane_trickster.initial_spells; sorcerer.divine_soul.affinity_neutrality; sorcerer.divine_soul.divine_magic; wizard.spellbook.level_1 | Hayır | 4 |
| Purify Food and Drink (`purify_food_and_drink`) | Cleric, Druid, Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.artificer_initiate_2014; feat.magic_initiate_2014; feat.ritual_caster_2014; sorcerer.divine_soul.divine_magic; warlock.book_of_ancient_secrets | Evet | 0 |
| Ray of Sickness (`ray_of_sickness`) | Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.death_domain.domain_spells; feat.aberrant_dragonmark; feat.magic_initiate_2014; feat.shadow_touched; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.undying.expanded_spell_list; wizard.spellbook.level_1 | Hayır | 2 |
| Sanctuary (`sanctuary`) | Cleric | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.artificer_initiate_2014; feat.magic_initiate_2014; paladin.devotion.oath_spells; paladin.redemption.oath_spells; sorcerer.divine_soul.divine_magic | Hayır | 2 |
| Searing Smite (`searing_smite`) | Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.forge_domain.domain_spells | Hayır | 1 |
| Shield (`shield`) | Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; race.githzerai.githzerai_psionics.shield; rogue.arcane_trickster.initial_spells; warlock.hexblade.expanded_spell_list; wizard.spellbook.level_1 | Hayır | 1 |
| Shield of Faith (`shield_of_faith`) | Cleric, Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.war_domain.domain_spells; feat.magic_initiate_2014; sorcerer.divine_soul.divine_magic | Hayır | 1 |
| Silent Image (`silent_image`) | Bard, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.magic_initiate_2014; feat.shadow_touched; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Sleep (`sleep`) | Bard, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.fey_touched; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; paladin.redemption.oath_spells; rogue.arcane_trickster.initial_spells; warlock.archfey.expanded_spell_list; wizard.spellbook.level_1 | Hayır | 2 |
| Snare (`snare`) | Druid, Ranger, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.artificer_initiate_2014; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Speak with Animals (`speak_with_animals`) | Bard, Druid, Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.nature_domain.domain_spells; feat.fey_touched; feat.magic_initiate_2014; feat.ritual_caster_2014; paladin.ancients.oath_spells; warlock.book_of_ancient_secrets | Evet | 2 |
| Tasha's Hideous Laughter (`tasha_s_hideous_laughter`) | Bard, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.fey_touched; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.great_old_one.expanded_spell_list; wizard.spellbook.level_1 | Hayır | 1 |
| Tenser's Floating Disc (`tenser_s_floating_disc`) | Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; feat.ritual_caster_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.book_of_ancient_secrets; wizard.spellbook.level_1 | Evet | 0 |
| Thunderous Smite (`thunderous_smite`) | Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets | Hayır | 0 |
| Thunderwave (`thunderwave`) | Bard, Druid, Sorcerer, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; cleric.tempest_domain.domain_spells; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 1 |
| Unseen Servant (`unseen_servant`) | Bard, Warlock, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.magic_initiate_2014; feat.ritual_caster_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; warlock.book_of_ancient_secrets; wizard.spellbook.level_1 | Evet | 0 |
| Witch Bolt (`witch_bolt`) | Sorcerer, Warlock, Wizard | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; feat.aberrant_dragonmark; feat.magic_initiate_2014; fighter.eldritch_knight.initial_spells; rogue.arcane_trickster.initial_spells; wizard.spellbook.level_1 | Hayır | 0 |
| Wrathful Smite (`wrathful_smite`) | Paladin | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets; warlock.hexblade.expanded_spell_list | Hayır | 1 |
| Zephyr Strike (`zephyr_strike`) | Ranger | bard.college_of_lore.additional_magical_secrets; bard.magical_secrets | Hayır | 0 |

## 56 Kanguen alt sınıf ipucu

| Büyü | Sahip / subclass | Kanguen kaynak | Kural kaynağı/sayfa | Sonuç | Değerlendirme |
|---|---|---|---|---|---|
| `animal_friendship` | Cleric / Doğa | PHB | Player's Handbook (2014) 61 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `armor_of_agathys` | Paladin / Conquest | XGE | Xanathar's Guide to Everything (2017) 37 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `bane` | Paladin / İntikam | PHB | Player's Handbook (2014) 88 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `bane` | Cleric / Mezar | XGE | Xanathar's Guide to Everything (2017) 19 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `bane` | Sorcerer / Kutsal Ruh | XGE | Xanathar's Guide to Everything (2017) 50 | **verified** | Divine Soul affinity table: the additional Sorcerer spell for the chosen affinity. |
| `bless` | Cleric / Yaşam | PHB | Player's Handbook (2014) 60 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `bless` | Sorcerer / Kutsal Ruh | XGE | Xanathar's Guide to Everything (2017) 50 | **verified** | Divine Soul affinity table: the additional Sorcerer spell for the chosen affinity. |
| `burning_hands` | Cleric / Işık | PHB | Player's Handbook (2014) 60 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `burning_hands` | Warlock / Zebani | PHB | Player's Handbook (2014) 109 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `charm_person` | Cleric / Hile | PHB | Player's Handbook (2014) 62 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `command` | Cleric / Bilgi | PHB | Player's Handbook (2014) 59 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `command` | Paladin / Crown | SCAG | Sword Coast Adventurer's Guide (2015) 132 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `command` | Warlock / Zebani | PHB | Player's Handbook (2014) 109 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `command` | Paladin / Conquest | XGE | Xanathar's Guide to Everything (2017) 37 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `compelled_duel` | Paladin / Crown | SCAG | Sword Coast Adventurer's Guide (2015) 132 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `cure_wounds` | Cleric / Yaşam | PHB | Player's Handbook (2014) 60 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `cure_wounds` | Warlock / Celestial | XGE | Xanathar's Guide to Everything (2017) 54 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `cure_wounds` | Sorcerer / Kutsal Ruh | XGE | Xanathar's Guide to Everything (2017) 50 | **verified** | Divine Soul affinity table: the additional Sorcerer spell for the chosen affinity. |
| `detect_magic` | Cleric / Arcana | SCAG | Sword Coast Adventurer's Guide (2015) 125 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `disguise_self` | Cleric / Hile | PHB | Player's Handbook (2014) 62 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `disguise_self` | Ranger / Gloom Stalker | XGE | Xanathar's Guide to Everything (2017) 42 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `dissonant_whispers` | Warlock / Kadim Olan | PHB | Player's Handbook (2014) 110 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `divine_favor` | Cleric / Savaş | PHB | Player's Handbook (2014) 63 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `ensnaring_strike` | Paladin / Kadimler | PHB | Player's Handbook (2014) 86 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `faerie_fire` | Cleric / Işık | PHB | Player's Handbook (2014) 60 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `faerie_fire` | Warlock / Baş Fey | PHB | Player's Handbook (2014) 108 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `false_life` | Cleric / Ölüm | DMG | Dungeon Master's Guide (2014) 96 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `false_life` | Warlock / Undying | SCAG | Sword Coast Adventurer's Guide (2015) 139 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `false_life` | Cleric / Mezar | XGE | Xanathar's Guide to Everything (2017) 19 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `fog_cloud` | Cleric / Fırtına | PHB | Player's Handbook (2014) 62 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `guiding_bolt` | Warlock / Celestial | XGE | Xanathar's Guide to Everything (2017) 54 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `hellish_rebuke` | Paladin / Oathbreaker | DMG | Dungeon Master's Guide (2014) 97 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `hunter_s_mark` | Paladin / İntikam | PHB | Player's Handbook (2014) 88 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `identify` | Cleric / Bilgi | PHB | Player's Handbook (2014) 59 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `identify` | Cleric / Ocak | XGE | Xanathar's Guide to Everything (2017) 18 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `inflict_wounds` | Paladin / Oathbreaker | DMG | Dungeon Master's Guide (2014) 97 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `inflict_wounds` | Sorcerer / Kutsal Ruh | XGE | Xanathar's Guide to Everything (2017) 50 | **verified** | Divine Soul affinity table: the additional Sorcerer spell for the chosen affinity. |
| `magic_missile` | Cleric / Arcana | SCAG | Sword Coast Adventurer's Guide (2015) 125 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `protection_from_evil_and_good` | Paladin / Bağlılık | PHB | Player's Handbook (2014) 85 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `protection_from_evil_and_good` | Ranger / Horizon Walker | XGE | Xanathar's Guide to Everything (2017) 42 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `protection_from_evil_and_good` | Ranger / Monster Slayer | XGE | Xanathar's Guide to Everything (2017) 43 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `protection_from_evil_and_good` | Sorcerer / Kutsal Ruh | XGE | Xanathar's Guide to Everything (2017) 50 | **verified** | Divine Soul affinity table: the additional Sorcerer spell for the chosen affinity. |
| `ray_of_sickness` | Cleric / Ölüm | DMG | Dungeon Master's Guide (2014) 96 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `ray_of_sickness` | Warlock / Undying | SCAG | Sword Coast Adventurer's Guide (2015) 139 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `sanctuary` | Paladin / Bağlılık | PHB | Player's Handbook (2014) 85 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `sanctuary` | Paladin / Redemption | XGE | Xanathar's Guide to Everything (2017) 38 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `searing_smite` | Cleric / Ocak | XGE | Xanathar's Guide to Everything (2017) 18 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `shield` | Warlock / Hexblade | XGE | Xanathar's Guide to Everything (2017) 55–56 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `shield_of_faith` | Cleric / Savaş | PHB | Player's Handbook (2014) 63 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `sleep` | Warlock / Baş Fey | PHB | Player's Handbook (2014) 108 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `sleep` | Paladin / Redemption | XGE | Xanathar's Guide to Everything (2017) 38 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `speak_with_animals` | Cleric / Doğa | PHB | Player's Handbook (2014) 61 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `speak_with_animals` | Paladin / Kadimler | PHB | Player's Handbook (2014) 86 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `tasha_s_hideous_laughter` | Warlock / Kadim Olan | PHB | Player's Handbook (2014) 110 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `thunderwave` | Cleric / Fırtına | PHB | Player's Handbook (2014) 62 | **verified** | The spell appears in the corresponding source subclass spell table. |
| `wrathful_smite` | Warlock / Hexblade | XGE | Xanathar's Guide to Everything (2017) 55–56 | **verified** | The spell appears in the corresponding source subclass spell table. |

## Düzeltmeler ve açık konular

1. Drow/Tiefling long-rest yenilemesi PHB Errata.
2. Hellish Rebuke 2. seviye cast.
3. Githzerai MToF 2018 p.11 Wisdom.
4. Firbolg büyü kullanımları ayrı.
5. Divine Soul yalnızca seçilen affinity büyüsünü verir.
6. Warlock patron listeleri auto-learn/auto-prepare değildir.
7. Domain/Oath always-prepared, prepared-limit dışıdır.
8. EK/AT 2+1 school filters.
9. Fey/Shadow Touched class-list restriction taşımaz.
10. Artificer Initiate free-cast ve spell-slot rotaları bağımsız.
11. Magic Initiate slot kullanımı Sage Advice koşuluna bağlı.

**Unresolved:** Ritual Caster, Book of Ancient Secrets, Fey/Shadow Touched, Artificer Initiate ve Aberrant Dragonmark sonuç spell-class kimliği, kaynak açıkça söylemediği yerde unresolved. Book of Ancient Secrets casting ability unresolved. Kaynakta normal known/prepared sınır entegrasyonu açık değilse feat routes null/feature-specific olarak tutuldu. Lisanslı orijinal baskı spot-check'i tamamlanmadı.

## Kapsam dışı
Ravnica, Strixhaven, Dragonlance dışarıda. Eberron kapsamı yalnızca Aberrant Dragonmark. 2024/5.5e ve UA yok.


## Kaynak provenansı çakışmaları

Kanguen envanterinin XGE kaynak locatory ile D&D Beyond'un resmî Legacy spell-compendium atfı arasında beş kayıt için çakışma bulundu. Aşağıdaki sayfalar resmî yayınevi dijital compendium kayıtlarıdır; bunlar tek başına orijinal basılı kitabın hangi baskıda ilk kez yayımlandığını kesinleştirmez. Bu nedenle matrisin Kanguen envanter kaynağı değiştirilmedi, çakışma ayrı kaydedildi ve orijinal EEPC/XGE baskı spot-check'i açık bırakıldı.

| Büyü | Kanguen envanter kaynağı | D&D Beyond Legacy atfı | Legacy kaydındaki sınıflar | Durum |
|---|---|---|---|---|
| Absorb Elements | XGE p.150 | EEPC p.150 | Druid, Ranger, Sorcerer, Wizard | Orijinal baskı kontrolü gerekli |
| Beast Bond | XGE p.150 | EEPC p.150 | Druid, Ranger | Orijinal baskı kontrolü gerekli |
| Catapult | XGE p.150 | EEPC p.150 | Sorcerer, Wizard | Orijinal baskı kontrolü gerekli |
| Earth Tremor | XGE p.155 | EEPC p.155 | Bard, Druid, Sorcerer, Wizard | Orijinal baskı kontrolü gerekli |
| Ice Knife | XGE p.157 | EEPC p.157 | Druid, Sorcerer, Wizard | Orijinal baskı kontrolü gerekli |

Resmî Legacy referansları: [Absorb Elements](https://www.dndbeyond.com/spells/2368-absorb-elements), [Beast Bond](https://www.dndbeyond.com/spells/2370-beast-bond), [Catapult](https://www.dndbeyond.com/spells/2372-catapult), [Earth Tremor](https://www.dndbeyond.com/spells/2378-earth-tremor), [Ice Knife](https://www.dndbeyond.com/spells/2384-ice-knife). Bu çakışma, direct class-list sınıflarını değiştirmez; ancak kaynak kitabı/orijinal yayın locator'ı kesinleştirilmeden kanonik kayıt üretimine geçilmemelidir.

## Kaynak dizini
- PHB 2014: class rules pp.54,58,66,84,90,101,107,114; class lists pp.207–210; feature pages pp.24,43,54–55,59–63,75,85–88,98,108–110,168–169.
- XGE 2017: Grave p.19, Forge p.18, Conquest p.37, Redemption p.38, Gloom/Horizon p.42, Monster Slayer p.43, Divine Soul p.50, Celestial p.54, Hexblade pp.55–56.
- SCAG 2015: Arcana p.125, Crown p.132, Undying p.139.
- DMG 2014: Death p.96, Oathbreaker p.97.
- Volo p.107; EEPC p.8; MToF 2018 p.11; TCoE pp.13,79–80; ERLW p.52; PHB Errata; Sage Advice Compendium.

## Kanonikleştirme öncesi geçiş kapısı
1. Main Developer Access Schema 1.1.0 proposal'ı onaylamalı.
2. Orijinal lisanslı baskı/PDF sayfaları spot-check edilmeli.
3. DMG/SCAG/XGE opsiyonları campaign gate açısından karara bağlanmalı.
4. Unresolved identity/ability/accounting semantics onaylanmalı.
5. Validator ve cantrip/1.2.0 regresyonları exact final HEAD'de PASS olmalı.

Bu rapor araştırma teslimatıdır; kanonik `access[]` verisi değildir.

