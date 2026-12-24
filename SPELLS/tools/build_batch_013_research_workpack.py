#!/usr/bin/env python3
"""Author the Batch 013 research-stage mechanics from explicit 2014 rule inputs.

This writes only a non-canonical research workpack. Primary PDF proof remains
unattested; the shared composer engine must still compose and receipt each effect.
"""
from __future__ import annotations
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
EXPECTED = {
    "aganazzar_s_scorcher": ("Aganazzar's Scorcher", "Aganazzar'ın Alevi", "XGE", 150),
    "aid": ("Aid", "Yardım", "PHB", 211),
    "alter_self": ("Alter Self", "Kendini Değiştir", "PHB", 211),
    "animal_messenger": ("Animal Messenger", "Haberci Hayvan", "PHB", 212),
    "arcane_lock": ("Arcane Lock", "Arcane Kilit", "PHB", 215),
    "augury": ("Augury", "Falcılık", "PHB", 215),
    "barkskin": ("Barkskin", "Kabukderi", "PHB", 217),
    "beast_sense": ("Beast Sense", "Hayvan Duyusu", "PHB", 217),
}

def rng(kind, distance=None, unit=None, shape=None, area_size=None, special=None):
    return {"kind": kind, "distance": distance, "unit": unit, "shape": shape,
            "area_size": area_size, "special_text": special}

def timed(amount, unit, ends_when=None):
    return {"kind": "timed", "amount": amount, "unit": unit,
            "ends_when": ends_when or [], "special_text": None}

def instant():
    return {"kind": "instant", "amount": None, "unit": None,
            "ends_when": [], "special_text": None}

def target(entity, role, count, spell_range=None, area=None, display=""):
    return {"entity_type": entity, "role": role, "count": count,
            "range": spell_range, "area": area, "display_text": display}

def count(minimum=1, maximum=1, unit="creatures"):
    return {"minimum": minimum, "maximum": maximum, "unit": unit}

def trigger(event="spell_cast", actor="caster", activation="automatic",
            conditions=None, armed=None, consume=False, display="Büyü etkisi kaydedildiğinde tetiklenir."):
    full = {"attack_outcome": None, "saving_throw_outcome": None, "movement": None,
            "area": None, "resource": None, "check_kind": None, "use_count": None}
    if conditions:
        full.update(conditions)
    return {"event_type": event, "actor_role": actor, "activation": activation,
            "conditions": full, "armed_by_effect_id": armed, "expires_on": None,
            "consume_on_trigger": consume, "display_text": display}

def effect(effect_id, target_obj, recipe_kind, trigger_obj=None, **fields):
    row = {"effect_id": effect_id, "kind": recipe_kind,
           "trigger": trigger_obj or trigger(), "target": target_obj, "trigger_text": None}
    row.update(fields)
    return row

def automation(effect_id, tier, steps, inputs, manual=None, reason=None):
    return {"effect_id": effect_id, "tier": tier, "automated_steps": steps,
            "required_inputs": inputs, "manual_steps": manual or [],
            "reason": reason or "Açık 2014 oyun kuralı, belirtilen girdiler ve tetiklerle çözülebilir."}

SELF = rng("self", special="Self")
TOUCH = rng("touch")
R30 = rng("point", 30, "feet")
R5 = rng("point", 5, "feet")
R60 = rng("point", 60, "feet")

def authored(spell_id):
    if spell_id == "aganazzar_s_scorcher":
        line = rng("self", shape="line",
                   area_size={"unit": "feet", "length": 30, "width": 5},
                   special="Caster'dan seçilen yönde 30 fit uzunluğunda, 5 fit genişliğinde çizgi.")
        t = target("creature", "all_eligible_creatures", count(1, None, "creatures"),
                   SELF, line, "Caster'dan kaynaklanan çizgideki tüm yaratıklar.")
        e = effect("aganazzars_scorcher_line_damage", t, "damage",
            damage={"dice": "3d8", "type": "fire",
                    "per_slot_level": {"dice": "1d8", "type": "fire"},
                    "per_character_level": [], "on_hit": None},
            save={"ability": "dexterity", "success": "Başarıda yarım hasar.",
                  "failure": "Başarısızlıkta tam hasar.", "special_text": None},
            area=line, scaling=[{"by": "spell_slot_level", "at_level": 3,
                                "property": "damage.dice", "value": "1d8"}],
            details={"base_damage_at_slot_level_2": "3d8",
                     "additional_damage_per_slot_level_above_2": "1d8",
                     "line_length_feet": 30, "line_width_feet": 5,
                     "origin": "caster", "direction_chosen_by_caster": True,
                     "success_damage_fraction": 0.5, "failure_damage_fraction": 1})
        a = automation(e["effect_id"], "B",
            ["Caster'ın seçtiği yönde 30×5 fit çizgiyi belirle.",
             "Çizgideki her yaratık için DEX kurtarışını büyü kurtarış DC'sine karşı çöz.",
             "Başarısızlığa 3d8 fire, başarıya yarım hasar uygula; 3. ve üzeri yuvalarda 2. seviye üstündeki her yuva için 1d8 ekle."],
            ["caster_position", "chosen_line_direction", "creatures_in_line",
             "target_dexterity_saves", "spell_save_dc", "spell_slot_level"])
        return [e], [a], {
            "description": "Caster'dan seçtiğin yönde 30 fit uzunluğunda ve 5 fit genişliğinde kükreyen bir alev çizgisi yayılır. Çizgideki her yaratık DEX kurtarışı yapar; başarısızlıkta 3d8 fire, başarıda yarım hasar alır. 2. seviye üzerindeki her yuva seviyesi hasarı 1d8 artırır.",
            "casting_time": {"kind":"action","amount":1,"unit":None,"trigger":None,"special_text":None},
            "range": SELF, "components":{"verbal":True,"somatic":True,"material":True},
            "material":{"required":True,"description_tr":"Bir kırmızı ejderhanın pulu.","cost_gp":None,"consumed":False},
            "duration":instant(), "concentration":False, "ritual":False}
    if spell_id == "aid":
        t = target("creature", "selected_target", count(1,3,"creatures"), R30,
                   display="Menzil içindeki en fazla üç seçilmiş yaratık.")
        d = timed(8,"hour",["8 saat dolduğunda."])
        e = effect("aid_hit_point_maximum_and_current_increase",t,"healing",
            duration=d,
            scaling=[
                {"by":"spell_slot_level","at_level":3,"property":"maximum_hp_increase","value":5},
                {"by":"spell_slot_level","at_level":3,"property":"current_hp_increase","value":5}],
            details={"maximum_hp_increase":5,"current_hp_increase":5,
                     "maximum_targets":3,"duration_hours":8,
                     "additional_current_and_maximum_hp_per_slot_level_above_2":5,
                     "not_temporary_hit_points":True,
                     "affects_current_and_maximum_hit_points":True})
        a = automation(e["effect_id"],"B",
            ["Bir ila üç hedef seç ve her birinin mevcut HP'sini ve maksimum HP'sini 5 artır.",
             "8 saatlik süre bitince bu büyünün maksimum HP artışını kaldır; mevcut HP değerini yeni maksimumun üzerine taşımadan normal kurala göre düzelt.",
             "3. ve üzeri yuvalarda 2. seviye üstündeki her yuva seviyesi için mevcut ve maksimum HP artışını 5 artır."],
            ["selected_target_ids","target_current_hp","target_maximum_hp","spell_slot_level","elapsed_duration"])
        return [e],[a],{
            "description":"Menzilindeki en fazla üç yaratığın mevcut HP'si ve maksimum HP'si süre boyunca 5 artar. 8 saat sürer; 2. seviye üstündeki her yuva seviyesi hedef başına her iki HP değerini 5 daha artırır.",
            "casting_time":{"kind":"action","amount":1,"unit":None,"trigger":None,"special_text":None},
            "range":R30,"components":{"verbal":True,"somatic":True,"material":True},
            "material":{"required":True,"description_tr":"Küçük bir beyaz kumaş şeridi.","cost_gp":None,"consumed":False},
            "duration":d,"concentration":False,"ritual":False}
    if spell_id == "alter_self":
        d = timed(1,"hour",["1 saat dolduğunda.","Concentration sona erdiğinde."])
        self_target = target("self","caster",count(),SELF,display="Büyüyü yapan.")
        aquatic = effect("alter_self_aquatic_adaptation",self_target,"speed",
            duration=d,
            movement={"distance":None,"unit":"feet","direction":"swim_speed_equal_to_walking_speed",
                      "movement_type":"voluntary","opportunity_attacks":None},
            details={"underwater_breathing":True,"gains_swimming_speed":True,
                     "swimming_speed_equals_walking_speed":True,"can_use_action_to_switch_options":True,
                     "chosen_form_option":"Aquatic Adaptation"})
        appearance = effect("alter_self_change_appearance",self_target,"illusion",
            duration=d,
            details={"can_change_height_weight_facial_features_voice_hair_and_other_appearance":True,
                     "same_size_as_original_form":True,"same_basic_limb_arrangement_and_shape":True,
                     "game_statistics_unchanged":True,
                     "clothing_and_equipment_change_not_defined_by_spell_text":True,
                     "cannot_mimic_different_size_creature":True,
                     "chosen_form_option":"Change Appearance",
                     "can_use_action_to_switch_options":True})
        natural = effect("alter_self_natural_weapons",self_target,"attack",
            duration=d,
            attack={"type":"melee_weapon_attack","range":5,"range_unit":"feet",
                    "uses_spell_attack_modifier":False,"ability_override":None,"attacks_per_cast":None},
            damage={"dice":"1d6","type":None,"per_slot_level":None,
                    "per_character_level":[],"on_hit":True},
            choices=["bludgeoning","piercing","slashing"],
            details={"chosen_form_option":"Natural Weapons",
                     "damage_type_choice":["bludgeoning","piercing","slashing"],
                     "unarmed_strikes_deal_1d6":True,"proficiency_with_unarmed_strikes":True,
                     "natural_weapons_are_magical":True,"attack_roll_bonus":1,
                     "damage_roll_bonus":1,"can_use_action_to_switch_options":True,
                     "weapon_attack_not_spell_attack":True})
        aa = automation(aquatic["effect_id"],"B",
            ["Aquatic Adaptation seçildiyse hedefe su altında nefes alma özelliği ver.",
             "Yüzme hızını hedefin o andaki yürüme hızına eşitle; hız değişirse bağlantıyı yeniden hesapla.",
             "Etkiyi 1 saat veya concentration sona erene kadar sürdür."],
            ["chosen_alter_self_option","target_walking_speed","concentration_state","elapsed_duration"])
        ab = automation(appearance["effect_id"],"C",
            ["Change Appearance seçildiyse boy, ağırlık, yüz, ses, saç ve diğer görünüş tercihlerini kaydet.",
             "Boyut ve temel uzuv düzeni kısıtlarını uygula; oyun istatistiklerini değiştirme.",
             "Caster eylem harcayarak görünüşü veya seçili Alter Self seçeneğini değiştirebilir."],
            ["chosen_alter_self_option","appearance_parameters","target_original_size","caster_action_event"],
            ["Taklit edilen kişinin ikna ediciliği, kimlik doğrulaması ve sosyal sonuçları GM tarafından değerlendirilir.",
             "2014 spell text clothing/equipment transformation tanımlamaz; otomasyon ekipmanı değiştirmez, gerekiyorsa GM adjudication gerekir."])
        an = automation(natural["effect_id"],"B",
            ["Natural Weapons seçildiyse silahsız saldırıları 1d6 ve seçilen bludgeoning/piercing/slashing tipiyle çöz.",
             "Silahsız saldırılarda proficiency uygula; doğal silah magical sayılır ve saldırı/hasar zarına +1 uygula.",
             "Caster eylem kullanarak mevcut seçeneği sonlandırıp başka Alter Self seçeneğine geçebilir."],
            ["chosen_alter_self_option","chosen_damage_type","unarmed_attack_event","attack_roll","damage_roll","caster_action_event"])
        return [aquatic,appearance,natural],[aa,ab,an],{
            "description":"Bir saat boyunca concentration ile üç seçenekten birini seçersin: Aquatic Adaptation su altında nefes ve yürüme hızına eşit yüzme hızı verir; Change Appearance görünüşünü değiştirir fakat boyut/temel şekil ve oyun istatistiklerini değiştirmez; Natural Weapons 1d6 türü seçilen büyülü doğal silah, silahsız saldırı proficiency'si ve saldırı/hasar zarlarına +1 verir. Eylemle seçeneği değiştirebilirsin.",
            "casting_time":{"kind":"action","amount":1,"unit":None,"trigger":None,"special_text":None},
            "range":SELF,"components":{"verbal":True,"somatic":True,"material":False},
            "material":{"required":False,"description_tr":None,"cost_gp":None,"consumed":False},
            "duration":d,"concentration":True,"ritual":False}
    if spell_id == "animal_messenger":
        d = timed(24,"hour",["Mesaj hedefe ulaştığında.","24 saat dolduğunda; mesaj kaybolur ve haberci hayvan caster'ın bulunduğu yere döner."])
        t = target("creature","selected_target",count(),R30,
                   display="Menzil içinde görülebilen Tiny Beast.")
        e = effect("animal_messenger_message_delivery",t,"communication",
            duration=d,
            details={"target_creature_type":"beast","maximum_size":"Tiny",
                     "recipient_must_match_general_description":True,
                     "destination_must_be_a_place_caster_has_visited":True,
                     "maximum_message_words":25,"caster_voice_is_reproduced":True,
                     "flying_travel_miles_per_24_hours":50,
                     "non_flying_travel_miles_per_24_hours":25,
                     "base_duration_hours":24,
                     "additional_duration_hours_per_slot_level_above_2":48,
                     "if_not_delivered_before_expiration_message_is_lost":True,
                     "undelivered_messenger_returns_to_caster":True,
                     "no_saving_throw_in_2014_text":True,
                     "no_charisma_save_or_cr_threshold_from_2024":True})
        a = automation(e["effect_id"],"C",
            ["Caster'ın gördüğü Tiny Beast'i, daha önce ziyaret ettiği varış yerini, alıcı tasvirini ve en fazla 25 kelimelik mesajı kaydet.",
             "Hayvan uçuyorsa 24 saatte 50 mil, uçmuyorsa 25 mil yolculuk kapasitesiyle süreyi takip et.",
             "Alıcı tasvire uyuyorsa mesajı caster'ın sesiyle ilet; süre dolmadan ulaşamazsa mesajı sil ve hayvanı caster'a geri döndür.",
             "2. seviye üzerindeki her yuva seviyesi süreye 48 saat ekler."],
            ["tiny_beast_target","visited_destination","recipient_description","message_word_count",
             "messenger_flight_capability","elapsed_travel_time","spell_slot_level"],
            ["Varış noktasının erişilebilirliği, alıcının genel tasvire uyup uymadığı ve yol engelleri GM tarafından karara bağlanır."],
            "Mesaj taşıma, yolculuk ve tanıma koşulları kısmen çevresel/GM değerlendirmesi gerektirir; 2014 metninde kurtulma zarı yoktur.")
        return [e],[a],{
            "description":"Menzil içinde gördüğün Tiny Beast'e en fazla 25 kelimelik mesaj verip daha önce ziyaret ettiğin bir yere gönderirsin. Uçan hayvan 24 saatte 50 mil, diğerleri 25 mil gider; alıcıyı genel tarifinden tanıyıp mesajı senin sesinle iletir. 24 saat içinde ulaşamazsa mesaj kaybolur ve hayvan geri döner. Daha yüksek her yuva seviyesi süreyi 48 saat artırır.",
            "casting_time":{"kind":"action","amount":1,"unit":None,"trigger":None,"special_text":None},
            "range":R30,"components":{"verbal":True,"somatic":True,"material":True},
            "material":{"required":True,"description_tr":"Bir parça yiyecek.","cost_gp":None,"consumed":False},
            "duration":d,"concentration":False,"ritual":True}
    if spell_id == "arcane_lock":
        d = {"kind":"until_dispelled","amount":None,"unit":None,
             "ends_when":["Büyü dispel edildiğinde.","Etkilenen giriş yolu fiziksel olarak kırılıp geçilebilir hale geldiğinde."],
             "special_text":"Until dispelled."}
        obj = target("object","selected_object",count(1,1,"objects"),TOUCH,
                     display="Dokunulan kapalı kapı, pencere, geçit, sandık veya başka giriş yolu.")
        e = effect("arcane_lock_closed_entryway",obj,"utility",
            duration=d,
            details={"valid_target_must_be_closed":True,
                     "caster_and_designated_creatures_can_open_normally":True,
                     "password_within_5_feet_suppresses_for_minutes":1,
                     "knock_spell_suppresses_for_minutes":10,
                     "break_or_pick_lock_dc_increase":10,
                     "otherwise_impassable_until_broken_dispelled_or_suppressed":True,
                     "material_gold_dust_cost_gp":25,"material_is_consumed":True})
        a = automation(e["effect_id"],"B",
            ["Kapalı giriş yoluna Arcane Lock durumunu uygula; caster ve cast sırasında belirlenmiş varlıkları izinli listeye ekle.",
             "DC ile kapı/kilit kırma veya açma denemelerine +10 uygula.",
             "5 fit içinde doğru parola söylenirse 1 dakika; Knock uygulanırsa 10 dakika boyunca kilidi bastır.",
             "Büyüyü dispel veya fiziksel kırılma koşulu gerçekleşene kadar sürdür."],
            ["target_object_id","target_is_closed","designated_creature_ids","password",
             "speaker_position","knock_spell_event","dispel_event","object_break_event"])
        return [e],[a],{
            "description":"Dokunduğun kapalı kapı, pencere, geçit, sandık veya giriş yolunu kilitlersin. Sen ve cast sırasında belirlediğin varlıklar normal açabilir. 5 fit içinde parola söylenmesi 1 dakika, Knock büyüsü 10 dakika bastırır. Kilidi kırma veya açma DC'si 10 artar. 25 gp değerindeki altın tozu tüketilir; büyü dispel edilene kadar sürer.",
            "casting_time":{"kind":"action","amount":1,"unit":None,"trigger":None,"special_text":None},
            "range":TOUCH,"components":{"verbal":True,"somatic":True,"material":True},
            "material":{"required":True,"description_tr":"En az 25 gp değerinde altın tozu; büyü tarafından tüketilir.","cost_gp":25,"consumed":True},
            "duration":d,"concentration":False,"ritual":False}
    if spell_id == "augury":
        t = target("self","caster",count(),SELF,display="Büyüyü yapanın planladığı eylem.")
        e = effect("augury_omen_reading",t,"utility",
            duration=instant(),
            details={"answers_a_specific_course_of_action_within_minutes":30,
                     "possible_omens":["weal","woe","weal_and_woe","nothing"],
                     "dm_selects_the_omen":True,
                     "does_not_account_for_later_circumstance_changes":True,
                     "after_first_cast_before_next_long_rest_each_additional_cast_adds_25_percent_random_result_chance":True,
                     "dm_rolls_repeat_cast_random_result_secretly":True,
                     "ritual_casting_available":True})
        a = automation(e["effect_id"],"C",
            ["Caster'ın sonraki 30 dakika içinde yapmayı planladığı belirli eylemi ve casting sayısını kaydet.",
             "İlk kullanımda DM dört omen sonucundan birini seçer: Weal, Woe, Weal and woe veya Nothing.",
             "Aynı uzun dinlenme bitmeden ilk kullanımdan sonraki her kullanım için kümülatif %25 rastgele sonuç olasılığını uygula; ilgili zarı DM gizlice atar."],
            ["planned_course_of_action","casts_since_last_long_rest","dm_omen_decision","secret_random_roll"],
            ["Omen sonucu ve rastgelelik zarı DM tarafından seçilip/atılır; büyü gelecek koşul değişikliklerini hesaba katmaz."],
            "Omen seçimi ve gizli rastgele sonuç açıkça DM kararına bırakılmıştır; otomatik sonuç uydurulmaz.")
        return [e],[a],{
            "description":"Ritüel olarak da kullanılabilen bu büyü, sonraki 30 dakika içinde yapmayı planladığın belirli bir eylemin olası sonucuna dair kehanet verir. DM Saadet, Elem, Saadet ve elem veya Hiçbir şey sonuçlarından birini seçer. Sonraki koşul değişikliklerini hesaba katmaz. Uzun dinlenmeden önce ilk kullanımdan sonraki her ek kullanım kümülatif %25 rastgele sonuç riski taşır; DM gizlice zar atar.",
            "casting_time":{"kind":"timed","amount":1,"unit":"minute","trigger":None,"special_text":None},
            "range":SELF,"components":{"verbal":True,"somatic":True,"material":True},
            "material":{"required":True,"description_tr":"En az 25 gp değerinde özel işaretlenmiş çubuklar, kemikler veya benzeri semboller.","cost_gp":25,"consumed":False},
            "duration":instant(),"concentration":False,"ritual":True}
    if spell_id == "barkskin":
        d = timed(1,"hour",["1 saat dolduğunda.","Concentration sona erdiğinde."])
        t = target("creature","selected_target",count(),TOUCH,
                   display="Dokunulan istekli yaratık.")
        e = effect("barkskin_ac_floor",t,"armor_class",
            bonus={"dice":"16","applies_to":"minimum_armor_class","uses":None,
                   "modifier_source":"Barkskin (2014 PHB)","exclusions":["Bu, AC'ye düz +16 bonus değildir."]},
            duration=d,
            details={"minimum_armor_class":16,"not_a_flat_plus_16_bonus":True,
                     "applies_regardless_of_armor_worn":True,"target_must_be_willing":True,
                     "2014_phb_value":16,"current_sage_advice_ac_17_version_conflict_requires_pdf_review":True})
        a = automation(e["effect_id"],"A",
            ["İstekli hedefin mevcut AC hesabını koru ve AC değerinin 16'nın altına düşmesini engelle.",
             "Barkskin'i +16 AC bonusu olarak ekleme; yalnızca minimum AC tabanı olarak uygula.",
             "1 saat veya concentration sona erdiğinde minimum AC korumasını kaldır."],
            ["target_ac_without_barkskin","armor_and_other_ac_effects","concentration_state","elapsed_duration"])
        return [e],[a],{
            "description":"Dokunduğun istekli yaratığın derisi kabuk gibi görünür. 2014 PHB metnine göre büyü süresince, giydiği zırhtan bağımsız olarak hedefin AC'si 16'nın altına düşemez. Bu +16 AC bonusu değildir. Concentration ile 1 saat sürer.",
            "casting_time":{"kind":"action","amount":1,"unit":None,"trigger":None,"special_text":None},
            "range":TOUCH,"components":{"verbal":True,"somatic":True,"material":True},
            "material":{"required":True,"description_tr":"Bir avuç meşe kabuğu.","cost_gp":None,"consumed":False},
            "duration":d,"concentration":True,"ritual":False}
    if spell_id == "beast_sense":
        d = timed(1,"hour",["1 saat dolduğunda.","Concentration sona erdiğinde.","Caster eylem kullanarak kendi duyularına döndüğünde."])
        t = target("creature","selected_target",count(),TOUCH,
                   display="Dokunulan istekli Beast.")
        e = effect("beast_sense_sensory_link",t,"utility",
            duration=d,
            details={"target_creature_type":"beast","target_must_be_willing":True,
                     "caster_uses_action_to_perceive_through_beast_eyes_and_ears":True,
                     "caster_gains_benefits_of_beasts_special_senses":True,
                     "caster_is_blinded_and_deafened_to_own_surroundings_while_linked":True,
                     "caster_uses_action_to_return_to_own_senses":True,
                     "link_duration_up_to_1_hour":True,
                     "kanguen_translation_omits_special_senses_sentence":True,
                     "manual_phb_page_217_confirmation_required":True})
        a = automation(e["effect_id"],"C",
            ["İstekli Beast hedefiyle 1 saatlik concentration bağlantısı kur.",
             "Caster eylem kullandığında Beast'in göz ve kulak duyularına geç; Beast'in özel duyularının faydalarını da aktar.",
             "Bağlantı sürerken caster kendi çevresine karşı blinded ve deafened olur.",
             "Caster başka bir eylemle kendi duyularına dönebilir; süre veya concentration bitince bağlantıyı kapat."],
            ["willing_beast_target","caster_action_event","beast_senses","concentration_state","elapsed_duration"],
            ["Kanguen çevirisinde özel duyular ve caster'ın blinded/deafened olması cümlesi eksik. Bu iki ayrıntı PHB 2014 p.217 PDF sayfasında elle doğrulanmadan canonical kabul edilmemelidir."])
        return [e],[a],{
            "description":"Ritüel olarak da kullanılabilen büyü, dokunduğun istekli bir Beast ile duyusal bağlantı kurar. Caster eylem kullanarak Beast'in gözlerinden görüp kulaklarından duyabilir; özel duyularının faydalarını alırken kendi çevresine karşı blinded ve deafened olur. Bir eylemle kendi duyularına döner. Concentration ile 1 saate kadar sürer.",
            "casting_time":{"kind":"action","amount":1,"unit":None,"trigger":None,"special_text":None},
            "range":TOUCH,"components":{"verbal":False,"somatic":True,"material":False},
            "material":{"required":False,"description_tr":None,"cost_gp":None,"consumed":False},
            "duration":d,"concentration":True,"ritual":True}
    raise ValueError("Unknown spell: "+spell_id)

def add_note(spell, text, field=None, source_ids=None):
    spell.setdefault("notes",[]).append({"kind":"research_note","text":text,
                                        "field":field,"source_ids":source_ids or []})

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--input",required=True)
    parser.add_argument("--output",required=True)
    args=parser.parse_args()
    batch=json.loads(Path(args.input).read_text(encoding="utf-8"))
    if batch.get("schema_version")!="1.2.0" or batch.get("ruleset") not in ("D&D 5e 2014","D&D 5e (2014)"):
        raise SystemExit("Only schema 1.2.0 / D&D 5e 2014 research inputs are allowed.")
    rows={x["id"]:x for x in batch.get("spells",[])}
    if set(rows)!=set(EXPECTED) or len(rows)!=8:
        raise SystemExit(f"Batch 013 inventory mismatch: {sorted(rows)}")
    backlog=json.loads((ROOT/"SPELLS/inventory/canonical-backlog-2014.json").read_text(encoding="utf-8"))
    level2_bucket=next(x for x in backlog["by_level"] if x["level"]==2)
    level2={item["id"]:item for item in level2_bucket["spells"]}
    if set(EXPECTED)-set(level2):
        raise SystemExit("Batch 013 IDs are missing from canonical-backlog-2014.json.")
    for sid,(name,tr,book,page) in EXPECTED.items():
        spell=rows[sid]
        item=level2[sid]
        if (item.get("name_original"),item.get("primary_source"),item.get("primary_page"))!=(name,book,page):
            raise SystemExit(f"{sid}: expected identity/source/page differs from canonical backlog.")
        classes=item.get("source_class_list_ids") or []
        if not classes or len(classes)!=len(set(classes)):
            raise SystemExit(f"{sid}: direct class-list inventory is empty or duplicated.")
        if spell.get("level")!=2 or spell.get("name_original")!=name:
            raise SystemExit(f"{sid}: level/name differs from canonical backlog.")
        # Hydration seeds one unverified errata placeholder. The official
        # apply-authority-audit command adds hashed errata rows but intentionally
        # retains unknown source rows, so remove only that exact placeholder.
        spell["sources"]=[x for x in spell.get("sources",[]) if not (
            x.get("role")=="errata" and x.get("source_id")==f"{sid}_official_errata_review"
        )]
        primary=[x for x in spell.get("sources",[]) if x.get("role")=="primary_rule"]
        translation=[x for x in spell.get("sources",[]) if x.get("role")=="translation_reference"]
        errata=[x for x in spell.get("sources",[]) if x.get("role")=="errata"]
        if len(primary)!=1 or len(translation)!=1 or len(errata)<2:
            raise SystemExit(f"{sid}: primary/translation/official errata source roles incomplete.")
        if primary[0].get("verified") is not False or primary[0].get("page") is not None or primary[0].get("blob_sha") is not None:
            raise SystemExit(f"{sid}: primary PDF attestation must remain pending.")
        if translation[0].get("verified") is not True or not translation[0].get("blob_sha"):
            raise SystemExit(f"{sid}: Kanguen translation must remain hash-pinned.")
        if any(x.get("verified") is not True or not x.get("blob_sha") for x in errata):
            raise SystemExit(f"{sid}: official errata source snapshots are not pinned.")
        effects,automations,fields=authored(sid)
        spell.update(fields)
        spell["id"]=sid
        spell["name_original"]=name
        spell["name_tr"]=tr
        spell["level"]=2
        spell["effects"]=effects
        spell["automation"]=automations
        spell["access"]=[]
        spell["status"]="needs_review"
        primary_id=primary[0]["source_id"]
        translation_id=translation[0]["source_id"]
        source_ids=[primary_id,translation_id]+[x["source_id"] for x in errata]
        field_map=next((n for n in spell.get("notes",[]) if n.get("kind")=="field_status_map"),None)
        if field_map is None:
            raise SystemExit(f"{sid}: field_status_map missing.")
        values=field_map["values"]
        for key in values:
            values[key]="unknown"
        values.update({
            "id":"normalized","name_tr":"normalized","name_original":"verified",
            "level":"verified","school":"verified","casting_time":"verified",
            "range":"verified","components":"verified","material":"verified",
            "duration":"verified","concentration":"verified","ritual":"verified",
            "description":"inferred" if sid=="beast_sense" else "verified",
            "higher_levels":"verified" if spell.get("higher_levels") else "not_applicable",
            "access":"inferred","effects":"verified","automation":"verified",
            "sources":"unknown","status":"unknown","notes":"verified"})
        field_map["source_ids"]=[primary_id,translation_id]
        field_map["text"]="20 kanonik alanın kanıt durumu. Kaynak sayfa locator'ı backlog'dan gelir; primary_rule PDF sayfa/hash attestasyonu yapılmadı. Canonical finalize yasaktır."
        add_note(spell,
            f"Batch 013 locator/check: {book} p.{page} is the canonical backlog page hint only, not proof. Direct class-list IDs re-read from canonical-backlog-2014.json: {', '.join(classes)}. Subclass and feature grants are excluded; access[] is intentionally empty until builder finalization rebuilds it.",
            "access",[primary_id,translation_id])
        add_note(spell,
            "Primary 2014 book PDF has not been privately indexed or manually inspected; printed-page attestation has not been performed. Keep primary_rule.verified=false, page=null, blob_sha=null and status=needs_review. Do not run finalize.",
            "sources",[primary_id])
        if sid=="aganazzar_s_scorcher":
            add_note(spell,
                "The current D&D Beyond spell-card lookup labels Aganazzar's Scorcher with Elemental Evil Player's Companion provenance, while the accepted 2014 backlog uses the XGE p.150 reprint. This workpack follows the backlog/XGE locator, but the exact reprint and printed page must be checked against the user's XGE 2017 PDF before attestation.",
                "sources",[primary_id,translation_id])
        if sid=="alter_self":
            add_note(spell,
                "2014 PHB p.211 Change Appearance lists appearance features and expressly preserves game statistics, but does not define a clothing/equipment transformation. The workpack does not alter gear; any such interaction remains a GM adjudication.",
                "effects",[primary_id,translation_id])
        if sid=="animal_messenger":
            add_note(spell,
                "2014 PHB text has no saving throw. The 2024 revision adds a Charisma save; that 2024 mechanic is excluded from this 2014 record.",
                "effects",[primary_id,translation_id])
        if sid=="barkskin":
            add_note(spell,
                "The 2014 PHB/Basics spell text sets a minimum AC of 16. The current Sage Advice page surfaced an AC 17 answer consistent with the revised 2024 wording; it is a version conflict, not grounds to rewrite this 2014 record. Confirm the printed PHB p.217 text manually.",
                "sources",[primary_id]+[x["source_id"] for x in spell["sources"] if x.get("role")=="rules_clarification"])
        if sid=="beast_sense":
            add_note(spell,
                "Kanguen hydration omits the printed sentence granting the benefits of the Beast's special senses and blinding/deafening the caster to their own surroundings. Those clauses are modelled as a review candidate and require manual PHB 2014 p.217 PDF inspection.",
                "description",[primary_id,translation_id])
    batch["batch_id"]="batch-013-level-2"
    batch["record_count"]=8
    out=Path(args.output)
    out.parent.mkdir(parents=True,exist_ok=True)
    out.write_text(json.dumps(batch,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print(f"Batch 013 authored research workpack: 8 spells | {sum(len(s['effects']) for s in rows.values())} typed effects | {sum(len(s['automation']) for s in rows.values())} automation.")
    print("Primary PHB/XGE PDF attestations intentionally pending; canonical finalization not performed.")
    return 0

if __name__=="__main__":
    raise SystemExit(main())
