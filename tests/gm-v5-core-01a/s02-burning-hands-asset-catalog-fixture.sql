-- Minimal Harita Motoru asset_catalog fixture for Burning Hands PostgreSQL 17 acceptance.
-- Production owns these rows in the versioned asset manifest; this file only creates the
-- exact registry shape and curated asset IDs in the disposable CORE-01A database.
BEGIN;

CREATE TABLE IF NOT EXISTS gm_scene.asset_catalog (
  asset_id text NOT NULL CHECK (
    char_length(asset_id) BETWEEN 1 AND 96
    AND translate(asset_id,'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-','')=''
  ),
  asset_version text NOT NULL CHECK (
    char_length(asset_version) BETWEEN 1 AND 32
    AND translate(asset_version,'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-','')=''
  ),
  asset_json jsonb NOT NULL CHECK (jsonb_typeof(asset_json)='object'),
  published_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY(asset_id,asset_version),
  CHECK (asset_json->>'assetId'=asset_id),
  CHECK (asset_json->>'version'=asset_version)
);

ALTER TABLE gm_scene.asset_catalog OWNER TO postgres;
ALTER TABLE gm_scene.asset_catalog ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE gm_scene.asset_catalog FROM PUBLIC,anon,authenticated,service_role;

INSERT INTO gm_scene.asset_catalog(asset_id,asset_version,asset_json)
SELECT value->>'assetId',value->>'version',value
FROM jsonb_array_elements($assets$
[
 {"assetId":"gm.manor.royal_standard_rug","version":"1.0.0","name":"Hanedan armalı halı","category":"ana_salon","file":"assets/gm.manor.royal_standard_rug/1.0.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":2,"footprintH":2,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{"flammable":true}},
 {"assetId":"gm.manor.tapestry_panel","version":"1.0.0","name":"Hanedan duvar halısı","category":"ana_salon","file":"assets/gm.manor.tapestry_panel/1.0.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":1,"footprintH":2,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{}},
 {"assetId":"gm.tundra.firewood_stack","version":"1.0.0","name":"Kesilmiş odun istifi","category":"kamp","file":"assets/gm.tundra.firewood_stack/1.0.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":1,"footprintH":1,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{"flammable":true}},
 {"assetId":"gm.undercroft.straw_pallet_bundle","version":"1.0.0","name":"Saman yatak yığını","category":"hücre_eşyası","file":"assets/gm.undercroft.straw_pallet_bundle/1.0.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":2,"footprintH":1,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{}},
 {"assetId":"prop_bed_double_01","version":"1.2.0","name":"Çift Kişilik Yatak","category":"mobilya/yatak","file":"assets/prop_bed_double_01/1.2.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":2,"footprintH":2,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{}},
 {"assetId":"prop_bed_single_01","version":"1.2.0","name":"Tek Kişilik Yatak","category":"mobilya/yatak","file":"assets/prop_bed_single_01/1.2.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":1,"footprintH":2,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{}},
 {"assetId":"prop_chest_wood_01","version":"1.2.0","name":"Ahşap Sandık","category":"mobilya/depolama","file":"assets/prop_chest_wood_01/1.2.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":1,"footprintH":1,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{}},
 {"assetId":"prop_sea_cargo_cargo_bale_01","version":"1.0.0","name":"Kumaş Balyası","category":"denizcilik/yük","file":"assets/prop_sea_cargo_cargo_bale_01/1.0.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":2,"footprintH":1,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{}},
 {"assetId":"prop_table_large_01","version":"1.2.0","name":"Büyük Dikdörtgen Masa","category":"mobilya/masa","file":"assets/prop_table_large_01/1.2.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":2,"footprintH":2,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{}},
 {"assetId":"prop_table_round_01","version":"1.2.0","name":"Yuvarlak Ahşap Masa","category":"mobilya/masa","file":"assets/prop_table_round_01/1.2.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":1,"footprintH":1,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{}},
 {"assetId":"prop_temple_prayer_rug_01","version":"1.2.0","name":"İbadet Halısı","category":"tapinak/halı","file":"assets/prop_temple_prayer_rug_01/1.2.0.png","format":"png","widthPx":512,"heightPx":512,"footprintW":2,"footprintH":1,"anchor":{"x":0.5,"y":0.5},"defaultRotation":0,"renderLayer":"fiziksel-nesne","variants":[],"tags":[],"gameplayProperties":{}}
]$assets$::jsonb) AS asset(value)
ON CONFLICT(asset_id,asset_version) DO NOTHING;

DO $fixture_check$
BEGIN
  IF (SELECT count(*) FROM gm_scene.asset_catalog
      WHERE asset_id IN (
        'gm.manor.royal_standard_rug','gm.manor.tapestry_panel',
        'gm.tundra.firewood_stack','gm.undercroft.straw_pallet_bundle',
        'prop_bed_double_01','prop_bed_single_01','prop_chest_wood_01',
        'prop_sea_cargo_cargo_bale_01','prop_table_large_01',
        'prop_table_round_01','prop_temple_prayer_rug_01'
      ))<>11 THEN
    RAISE EXCEPTION 'BURNING_HANDS_ASSET_FIXTURE_INCOMPLETE';
  END IF;
END
$fixture_check$;

COMMIT;
