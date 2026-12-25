# Batch 013 — 2. seviye ilk sekiz büyü: araştırma teslimatı

**Tarih:** 2026-12-24  
**Repository:** \`RazielSekai/gm-masasi-cloud\`  
**Branch:** \`research/spell-library\`  
**Ruleset:** D&D 5e 2014  
**Schema:** \`SPELLS/schema/spell.schema.1.2.0.json\` (değiştirilmedi)  
**Teslimat seviyesi:** Tamamlanmış araştırma workpack'i; canonical kayıt değil.

## Kapsam ve backlog doğrulaması

Sekiz ID, kaynak kodu, sayfa locator'ı ve doğrudan sınıf listesi \`SPELLS/inventory/canonical-backlog-2014.json\` dosyasından yeniden okunur. Builder da aynı backlog girdisini tekrar doğrular. Envanter sayfası yalnız locator'dır; birincil PDF provenansı yerine geçmez.

| ID | Büyü | Locator | Doğrudan sınıf listeleri |
|---|---|---|---|
| \`aganazzar_s_scorcher\` | Aganazzar's Scorcher | XGE p.150 | Sorcerer, Wizard |
| \`aid\` | Aid | PHB p.211 | Cleric, Paladin |
| \`alter_self\` | Alter Self | PHB p.211 | Sorcerer, Wizard |
| \`animal_messenger\` | Animal Messenger | PHB p.212 | Bard, Druid, Ranger |
| \`arcane_lock\` | Arcane Lock | PHB p.215 | Wizard |
| \`augury\` | Augury | PHB p.215 | Cleric |
| \`barkskin\` | Barkskin | PHB p.217 | Druid, Ranger |
| \`beast_sense\` | Beast Sense | PHB p.217 | Druid, Ranger |

## Mekanik model

Workpack'te **10 typed effect ve 10 birebir automation** bulunur. Her effect shared \`spell_research_engine.py research compose-effects\` komutuyla schema 1.2.0'ye göre kompoze edilir; adapter effect nesnesinin tam eşitliğini ve effect başına tek source-linked receipt'i denetler.

1. **Aganazzar's Scorcher:** Caster'dan çıkan 30 × 5 fit line; DEX save, başarısızlıkta 3d8 fire, başarıda yarım; 2. seviye üstündeki her slot için +1d8.
2. **Aid:** 30 fit içindeki en fazla üç hedefin current HP ve maximum HP değerleri 5 artar; 8 saat. 3. ve üzeri slot seviyesi başına her iki değer +5. Temporary HP olarak modellenmez.
3. **Alter Self:** Birbirinden ayrı üç seçenek: Aquatic Adaptation (su altında nefes, yürüme hızına eşit yüzme), Change Appearance (boyut/temel şekil ve oyun istatistikleri korunur; kıyafet/ekipman değişimi PHB metninde tanımlı değildir ve otomatik uygulanmaz; eylemle seçenek değiştirilebilir), Natural Weapons (seçilen bludgeoning/piercing/slashing tipiyle 1d6, unarmed proficiency, magical, attack ve damage zarlarına +1). Seçenek değiştirme eylem gerektirir.
4. **Animal Messenger:** 2014 metnine göre Tiny Beast, en fazla 25 kelime, daha önce ziyaret edilmiş hedef, alıcı genel tasviri, uçan/diğer hayvan için sırasıyla 50/25 mil/24 saat. Süre 24 saat; zamanında ulaşamazsa mesaj kaybolur ve hayvan döner. 2. seviye üstü slot başına süre +48 saat. 2014 metninde saving throw yok.
5. **Arcane Lock:** Kapalı giriş yoluna dokunma; 25 gp altın tozu tüketilir; until dispelled. Belirlenen varlıklar normal açar; 5 fit içindeki parola 1 dakika, Knock 10 dakika bastırır; kırma/kilit açma DC'si +10.
6. **Augury:** 1 dakika casting, ritual, en az 25 gp sembol; sonraki 30 dakika içindeki belirli eylem için Weal, Woe, Weal and woe veya Nothing. Sonuç DM tarafından seçilir. Uzun dinlenme öncesinde ilk kullanımdan sonraki her ek cast, kümülatif %25 rastgele sonuç olasılığı getirir; DM gizlice zar atar.
7. **Barkskin:** İstekli hedefin AC'si 1 saat concentration süresince 16'nın altına inmez. Bu +16 bonus değildir; minimum AC tabanıdır.
8. **Beast Sense:** İstekli Beast ile 1 saat concentration, ritual; caster eylemle Beast'in göz/kulak duyularına geçer ve eylemle kendi duyularına döner. Özel duyuların faydası ve caster'ın kendi çevresine karşı blinded/deafened olması da araştırma modeline dahil edildi; aşağıdaki manuel kaynak kontrolü açık.

## Kaynak araştırması ve sürüm ayrımları

- Kanguen 5eTürkçe 1.44.0 PHB/XGE ham kayıtları Git blob SHA ile doğrulanır ve yalnız translation reference olarak tutulur.
- Resmî 2014 PHB Errata v3.0, XGE Errata v1.0, ilgili güncel D&D Beyond consolidated errata sayfaları ve Sage Advice current/legacy kayıtları shared research engine tarafından indirilir, hash-pinned olur ve spell-name eşleşmeleri dossier/authority JSON'a yazılır.
- Resmî errata/Sage Advice isim arama eşleşmesi tek başına kural değişikliği değildir. Doğrudan isim eşleşmemesi de "errata yok" kanıtı değildir. Her olası eşleşme bağlamda insan incelemesi gerektirir.
- **Animal Messenger:** 2014 PHB metninde CHA save yoktur. 2024 revizyonunda görülen CHA save 2014 kaydına taşınmamıştır.
- **Barkskin:** 2014 PHB metninin AC tabanı 16'dır. Güncel Sage Advice sayfasında AC 17 yanıtı görünür; bu, revize 2024 metniyle sürüm uyuşmazlığıdır. 2014 kaydı 16 olarak kalır ve basılı PHB p.217 manuel inceleme kapısında tutulur.
- **Aganazzar's Scorcher:** Backlog ve Kanguen XGE p.150 kaydını gösterir; güncel dijital kart atfı Elemental Evil Player's Companion kökenini de gösterir. Bu iş XGE 2017 reprint locator'ını izler; kullanıcı XGE PDF'sinde basılı p.150 girişini teyit etmelidir.
- **Beast Sense:** Kanguen hydration özel duyular ve caster'ın blinded/deafened olması cümlesini eksik bırakır. Bu iki ayrıntı primary PDF sayfası elle incelenmeden canonical kabul edilemez.
- **Aid:** current Sage Advice üzerinde isim eşleşmesi, Aid'in bir bileşen örneği olarak anılmasından kaynaklanabilir; bunu HP artışı/stacking hakkında özel ruling gibi yorumlama.

Resmî referanslar:
- [D&D 5e 2014 Basic Rules — Spells](https://www.dndbeyond.com/sources/dnd/basic-rules-2014/spells)
- [Official PHB errata v3.0 PDF](https://media.wizards.com/2021/dnd/downloads/PH-Errata.pdf)
- [Official XGE errata v1.0 PDF](https://media.wizards.com/2020/dnd/downloads/XGtE-Errata.pdf)
- [PHB consolidated errata](https://www.dndbeyond.com/sources/dnd/sae/players-handbook-2014)
- [XGE consolidated errata](https://www.dndbeyond.com/sources/dnd/sae/xanathars-guide-to-everything)
- [Sage Advice Compendium](https://www.dndbeyond.com/sources/dnd/sae/sage-advice-compendium)

## Research-stage ve primary PDF sınırı

Sekiz primary_rule satırı özellikle şu durumda kalır:
- \`verified=false\`
- \`page=null\`
- \`blob_sha=null\`
- tüm kayıtlar \`status=needs_review\`

PHB 2014 ve XGE 2017 kullanıcıya ait PDF'leri private cache altında indekslenmeli, ilgili basılı sayfalar tek tek açılıp manuel incelenmeli ve \`research attest-primary --confirm-page-inspected\` ile atteste edilmelidir. Bu yapılmadan \`spell_batch_builder.py finalize\` çalıştırılmaz ve \`SPELLS/batches/batch-013-level-2.json\` oluşturulmaz.

Batch 011–012 için mevcut 16 primary PDF attestation da aynı şekilde beklemededir. Bu nedenle 011–013 toplam 24 kayıt araştırma aşamasında kalır.

## Otomasyon ve CI kabul koşulları

- Tam 20 canonical field ve 20 alanlı \`field_status_map\`.
- Backlog ID/source/page/direct-class-list eşleşmesi.
- Kanguen translation blob SHA ve resmi errata kaynak SHA'ları.
- Primary PDF attestation guard'ı.
- Her spell için ayrı typed effect; 10/10 effect ID ↔ automation ID parity.
- Composer engine receipt: her effect için tam bir source-linked receipt; authored effect nesneleri aynen korunur.
- 2014 mekanik pozitif vektörleri: 8/8.
- Bilinçli negatif mutasyonlar: Aganazzar DEX→CON, Animal Messenger'a 2024 CHA save eklenmesi, Barkskin AC 16→17, Aid'i temporary HP sayma, Arcane Lock materyalini tüketilmemiş yapma, Augury DM seçimini kaldırma. Altı mutasyonun tamamı reddedilmelidir.
- Batches 001–012 regresyonları ve schema 1.2.0 koruması aynı canonical workflow'da koşar.



## Final CI verification (2026-12-24)

- **Code tested HEAD:** `2064b071d0913f5ec054ff6f53aa466cc037eca7`.
- **Canonical/research workflow:** [Run #155, SUCCESS](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51503775182). The workflow ran all 53 steps without failure.
- **Access/proposal regression:** [SUCCESS](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51503775030) on the same tested HEAD.
- **Shared tools:** builder 17/17 tests; composer adapter 4/4 tests; research engine 21/21 tests.
- **Batch 013:** 8/8 backlog/source identity; 10/10 typed-effect schema; 10/10 effect-to-automation parity; 8/8 targeted 2014 mechanics vectors; six negative mutations rejected (6/6).
- **Composer:** 10 typed effects composed atomically; 10/10 exact effect-object parity; 10/10 source-linked receipts retained, one per effect.
- **Regression preservation:** Batch 011 and 012 research validators passed; all existing canonical batch, semantic, Batch 008/009/010, inventory, level-1 access preflight and SRD 5.1 crosswalk checks passed. The SRD crosswalk suite ran 27/27 tests.
- **Attestation gate:** 24 research-stage records / 24; primary PDF attestations pending 24/24. Canonical final mechanics step was skipped by design because no printed-page attestations exist.
- **Generated artifact commit:** `49da88a63f3a3b824e7293886b318eed5df2044b` (`Deliver Batch 013 second-level spell research workpack`) adds only the generated Batch 013 workpack and official authority report after the tested workflow passed.
- **Current branch HEAD:** `49da88a63f3a3b824e7293886b318eed5df2044b`. This is the workflow-generated artifact commit; code was tested at the parent SHA above.
- **PR #2:** remains open / Draft / unmerged.

The workpack blob SHA is `2512567b3f0b66341c2d7a4844026e001563bf41`; the official authority report blob SHA is `d88dc0ce5984e51351847e24a01a0cb35f89c24a`.