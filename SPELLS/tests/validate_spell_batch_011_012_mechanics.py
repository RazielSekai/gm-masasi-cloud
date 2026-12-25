#!/usr/bin/env python3
"""Exact Batch 011/012 mechanics and builder finalization regression tests."""
import json
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
B=ROOT/'SPELLS/batches'
b11=json.loads((B/'batch-011-level-1.json').read_text(encoding='utf-8'))
b12=json.loads((B/'batch-012-level-1.json').read_text(encoding='utf-8'))
inv=json.loads((ROOT/'SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json').read_text(encoding='utf-8'))
inventory={x['id']:x for x in inv['spells']}
review=(ROOT/'SPELLS/reviews/REVIEW_010_BATCH_011_012_2026-12-23.md').read_text(encoding='utf-8')
expected11={'magic_missile','purify_food_and_drink','ray_of_sickness','searing_smite','silent_image','sleep','snare','speak_with_animals'}
expected12={'tasha_s_hideous_laughter','tenser_s_floating_disc','thunderous_smite','thunderwave','unseen_servant','witch_bolt','wrathful_smite','zephyr_strike'}
assert {x['id'] for x in b11['spells']}==expected11
assert {x['id'] for x in b12['spells']}==expected12
all_records=b11['spells']+b12['spells']
assert len(all_records)==16
assert b11['record_count']==8 and b12['record_count']==8
for batch in (b11,b12):
    assert batch['ruleset']=='D&D 5e 2014' and batch['schema_version']=='1.2.0'
for s in all_records:
    assert s['level']==1 and len(s)==20
    assert s['status']=='verified'
    assert [a['class_id'] for a in s['access']]==inventory[s['id']]['source_class_list_ids']
    assert all(a['scope']=='class' and a['access_type']=='class_list' and a['subclass_id'] is None and a['feature_id'] is None and a['race_id'] is None for a in s['access'])
    maps=[n for n in s['notes'] if n['kind']=='field_status_map']
    assert len(maps)==1 and len(maps[0]['values'])==20 and set(maps[0]['values'])==set(s)
    assert {'primary_rule','translation_reference','errata'} <= {x['role'] for x in s['sources']}
    assert len(s['effects'])>0 and len(s['effects'])==len(s['automation'])
    assert {x['effect_id'] for x in s['effects']}=={x['effect_id'] for x in s['automation']}
    assert all(x['verified'] is True for x in s['sources'])
def fx(spell): return {x['effect_id']:x for x in spell['effects']}
m=next(x for x in all_records if x['id']=='magic_missile'); e=fx(m)['magic_missile_dart_damage']
assert e['damage']['dice']=='1d4+1' and e['damage']['type']=='force' and e['details']['automatic_hit'] and e['details']['no_attack_roll']
assert e['details']['base_darts_per_cast']==3 and e['details']['additional_darts_per_slot_level_above_1']==1
p=next(x for x in all_records if x['id']=='purify_food_and_drink'); e=fx(p)['purify_food_drink_nonmagical_food']
assert p['ritual'] and p['range']['distance']==10 and e['area']['area_size']['radius']==5 and e['details']['nonmagical_only']
r=next(x for x in all_records if x['id']=='ray_of_sickness'); e=fx(r)
assert e['ray_of_sickness_spell_attack']['attack']['type']=='ranged_spell_attack'
assert e['ray_of_sickness_poison_damage']['damage']['dice']=='2d8' and e['ray_of_sickness_poisoned']['save']['ability']=='constitution'
s=next(x for x in all_records if x['id']=='searing_smite'); e=fx(s)
assert s['concentration'] and e['searing_smite_turn_start_burn']['trigger']['event_type']=='turn_started'
assert e['searing_smite_turn_start_burn']['save']['success'].startswith('Başarıda büyü sona erer')
assert e['searing_smite_turn_start_burn']['details']['damage_only_on_failed_save']
si=next(x for x in all_records if x['id']=='silent_image'); e=fx(si)
assert e['silent_image_visual_illusion']['area']['area_size']['side']==15 and e['silent_image_visual_illusion']['details']['purely_visual']
assert e['silent_image_move_illusion']['details']['activation_cost']=='action'
sl=next(x for x in all_records if x['id']=='sleep'); e=fx(sl)['sleep_hit_point_pool_unconscious']
assert not sl['concentration'] and e['details']['hit_point_pool_dice']=='5d8' and e['details']['additional_pool_per_slot_level_above_1']=='2d8'
assert e['details']['exclude_undead'] and e['details']['exclude_creatures_immune_to_charmed']
sn=next(x for x in all_records if x['id']=='snare'); e=fx(sn)
assert sn['casting_time']['kind']=='timed' and sn['casting_time']['amount']==1 and sn['material']['consumed']
assert '25 fit' in sn['material']['description_tr'] and sn['duration']['amount']==8
assert e['snare_trap_creation']['area']['area_size']['radius']==5
assert e['snare_trigger_and_restrain']['save']['ability']=='dexterity' and e['snare_trigger_and_restrain']['details']['trigger_sizes']==['small','medium','large']
assert e['snare_arcana_release']['details']['check']=='intelligence_arcana'
sp=next(x for x in all_records if x['id']=='speak_with_animals'); e=fx(sp)['speak_with_animals_beast_communication']
assert sp['ritual'] and e['details']['creature_type']=='beast' and e['details']['memory_window']=='past_24_hours'
th=next(x for x in all_records if x['id']=='tasha_s_hideous_laughter'); e=fx(th)
assert e['tasha_laughter_initial_save_and_conditions']['save']['ability']=='wisdom'
assert e['tasha_laughter_initial_save_and_conditions']['details']['immune_if_intelligence_4_or_lower']
assert e['tasha_laughter_repeat_saves']['details']['advantage_if_damage_triggered']
td=next(x for x in all_records if x['id']=='tenser_s_floating_disc'); e=fx(td)
assert e['tenser_disk_summon_and_capacity']['details']['maximum_capacity_pounds']==500
assert e['tenser_disk_follow_and_path']['details']['immobile_when_caster_within_20_feet']
assert e['tenser_disk_follow_and_path']['details']['cannot_cross_elevation_change_10_feet_or_more']
assert e['tenser_disk_follow_and_path']['details']['ends_if_caster_more_than_100_feet_away']
ts=next(x for x in all_records if x['id']=='thunderous_smite'); e=fx(ts)
assert e['thunderous_smite_thunder_damage']['damage']['dice']=='2d6' and e['thunderous_smite_push_and_prone']['save']['ability']=='strength'
tw=next(x for x in all_records if x['id']=='thunderwave'); e=fx(tw)
assert e['thunderwave_creature_thunder_damage']['save']['ability']=='constitution'
assert e['thunderwave_creature_thunder_damage']['details']['success_damage_fraction']==0.5
assert e['thunderwave_failed_save_push']['trigger']['conditions']['saving_throw_outcome']=='failure'
assert e['thunderwave_unsecured_object_push']['details']['object_must_be_completely_within_area']
us=next(x for x in all_records if x['id']=='unseen_servant'); e=fx(us)
assert us['ritual'] and e['unseen_servant_summon']['details']['ac']==10 and e['unseen_servant_summon']['details']['hit_points']==1
assert e['unseen_servant_bonus_action_commands']['movement']['distance']==15 and e['unseen_servant_bonus_action_commands']['details']['ends_if_task_would_move_servant_more_than_60_feet_away']
wb=next(x for x in all_records if x['id']=='witch_bolt'); e=fx(wb)
assert wb['range']['distance']==30 and e['witch_bolt_initial_lightning_damage']['damage']['per_slot_level']['dice']=='1d12'
assert e['witch_bolt_repeat_lightning_damage']['damage']['per_slot_level'] is None and e['witch_bolt_repeat_lightning_damage']['details']['requires_caster_action_each_turn']
ws=next(x for x in all_records if x['id']=='wrathful_smite'); e=fx(ws)
assert e['wrathful_smite_frightened_condition']['save']['ability']=='wisdom'
assert e['wrathful_smite_wisdom_check_escape']['details']['check']=='wisdom_ability_check_not_saving_throw'
zs=next(x for x in all_records if x['id']=='zephyr_strike'); e=fx(zs)
assert e['zephyr_strike_empowered_weapon_attack']['damage']['dice']=='1d8'
assert e['zephyr_strike_empowered_weapon_attack']['movement']['distance']==30
assert e['zephyr_strike_empowered_weapon_attack']['details']['walking_speed_increases_whether_attack_hits_or_misses']
assert 'UA Starter Spells' in ' '.join(n['text'] for n in sn['notes']+zs['notes'])
assert 'PHB Errata v3.0' in review and 'XGE Errata v1.0' in review
assert '25 fit ip' in review and 'Magic Missile' in review
print('Batch 011 exact mechanics: 8/8 PASS')
print('Batch 012 exact mechanics: 8/8 PASS')
print('Source/errata/UA-vs-published review assertions: PASS')
print('Builder finalization direct-list access, source/effect parity: 16/16 PASS')
