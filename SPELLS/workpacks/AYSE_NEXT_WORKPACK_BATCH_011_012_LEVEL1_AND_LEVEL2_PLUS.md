# Ayşecik çalışma paketi — Batch 011 ve 012, ardından seviye 2+

**Tarih:** 2026-12-23  
**Repository:** `RazielSekai/gm-masasi-cloud`  
**Branch:** `research/spell-library`  
**Çalışma tabanı:** güncel PR #2 `research/spell-library` HEAD'inden ilerle; eski handoff SHA'larını güncel sanma.  
**PR:** #2 — açık / Draft / unmerged kalacak  
**Ruleset:** D&D 5e 2014  
**Kanonik şema:** `SPELLS/schema/spell.schema.1.2.0.json` — değiştirme.

## ZORUNLU: ortak büyü üretim aracını kullan

**Her batch'te, her seviyede bu aracı kullan.** Bu talimat yalnız Batch 013 / 2. seviye için değil; bundan sonraki bütün 2014 büyü üretimleri için kalıcı çalışma kuralıdır.

Araç: `SPELLS/tools/spell_batch_builder.py` (tek ve zorunlu CLI giriş noktası)  
Araştırma motoru: `SPELLS/tools/spell_research_engine.py` (builder'ın `research` alt komutları üzerinden çağrılır)  
Testleri: `SPELLS/tools/test_spell_batch_builder.py` ve `SPELLS/tools/test_spell_research_engine.py`

**Bu görevde eski/ayrı Spell Factory PR #22 aracını veya elle JSON yazma yöntemini kullanma.** Yalnız bu dalda bulunan `spell_batch_builder.py` ve onun `research` alt komutlarını kullan. Finalizer, primary PDF attestation + errata audit makbuzu + effect composer makbuzları bulunmayan kaydı reddeder. Bu kanıt kapısını atlamaya çalışma.

Önce aracı ve iki test dosyasını oku. Komutları repository root'undan çalıştır. Her batch'in workpack/draft dosyaları branch'te hazır; önce bu izlenen dosyaları oku, sonra aşağıdaki adımları aynı ID setiyle üret.

### A. Kanguen veri snapshot'ını indir ve doğrula (her yeni ortamda bir kez)

~~~bash
python SPELLS/tools/spell_batch_builder.py fetch-kanguen
python SPELLS/tools/spell_batch_builder.py audit-kanguen
python SPELLS/tools/spell_batch_builder.py audit-hydration
~~~

- Üç ham veri dosyası SPELLS/workpacks/cache/kanguen/ içine indirilir.
- İndirme, envanterde kayıtlı Git blob SHA-1 değerlerine göre doğrulanır. İçerik değişmişse sessizce kabul edilmez.
- audit-kanguen, PHB/XGE/SCAG toplam 460 kaydı envanterle ad, kaynak, seviye, okul ve basılı sayfa locator'ı bakımından karşılaştırır.
- Cache geçici girdidir; canonical batch veya yeni kaynak kanıtı değildir.
- audit-hydration, 460 büyünün hangi temel alanlarının güvenli biçimde seed edilebildiğini seviyeye göre sayar; özel/çoklu biçimleri tek tek listeler. Bu liste Ayşe'nin manuel araştırma istisnalarıdır, otomatik doğrulama değildir.

### B. Her batch için workpack + 20 alanlı taslak üret

~~~bash
# Kalan büyüleri listele
python SPELLS/tools/spell_batch_builder.py list --level 1

# Örnek: ilk sekiz büyü
python SPELLS/tools/spell_batch_builder.py prepare --level 1 --batch-id batch-011-level-1 --size 8

# Sonraki sekiz
python SPELLS/tools/spell_batch_builder.py prepare --level 1 --batch-id batch-012-level-1 --size 8
~~~

Bu iki batch'in authoring workpack ve 20 alanlı draft dosyaları repoda izleniyor:
- `SPELLS/workpacks/drafts/batch-011-level-1.authoring.json`
- `SPELLS/workpacks/drafts/batch-011-level-1.draft-batch.json`
- `SPELLS/workpacks/drafts/batch-012-level-1.authoring.json`
- `SPELLS/workpacks/drafts/batch-012-level-1.draft-batch.json`

Yerel ortamda bunları yeniden hazırlayacaksan önce mevcut dosyaların hash/diff'ini kontrol et. `prepare` mevcut dosyaların üstüne varsayılan olarak yazmaz; yalnızca bilinçli karşılaştırma/yenileme için `--force` kullan. Ayşe'nin asıl üretim girdisi aşağıda belirtilen `.kanguen-seeded.json` dosyalarıdır.

İki dosya oluşur:
- SPELLS/workpacks/drafts/<batch-id>.authoring.json
- SPELLS/workpacks/drafts/<batch-id>.draft-batch.json

Companion dosya 20 alanı, nested nesneleri ve tüm alanları kapsayan field_status_map iskeletini hazırlar. Bu ilk taslakta effects, automation ve sources boştur; doğrudan kaynak araştırması henüz yapılmış sayılmaz.

### C. Kanguen alanlarını otomatik hydrate et

~~~bash
python SPELLS/tools/spell_batch_builder.py hydrate --input SPELLS/workpacks/drafts/batch-011-level-1.draft-batch.json --output SPELLS/workpacks/drafts/batch-011-level-1.kanguen-seeded.json
~~~

Hydration, SHA'sı doğrulanmış Kanguen 1.44.0 ham girdisinden güvenli biçimde eşlenen alanları doldurur: Türkçe ad, seviye, okul, kullanım süresi, menzil/alan şekli, V/S/M bileşenleri, materyal açıklaması/değeri/tüketimi, süre, concentration, ritual, Türkçe açıklama ve varsa higher-level metni. Ayrıca Kanguen translation_reference kaynağını sabit URL + blob SHA ile ekler.

**Bu veri birincil kural kitabı değildir.** Hydrate edilen alanlar inferred kalır; kayıt needs_review olur. primary_rule ve errata kaynak satırları verified:false bırakılır. Kanguen dosya hash'inin doğrulanması yalnız indirilen çeviri snapshot'ının bütünlüğünü ispatlar; PHB/XGE/SCAG metninin, errata kararının veya çevirinin kurala uygunluğunun doğrulandığı anlamına gelmez.

Kanguen'in tek alana güvenle eşlenemeyen çoklu/special casting time, çoklu/special duration ve özel menzil biçimleri __TODO__ olarak bırakılır. Bunları elle, 2014 basılı kaynağa bakarak çöz. Kanguen'de higher-level alanı yoksa higher_levels:null seed edilir ama kanıt durumu unknown kalır; birincil kaynakta yokluğu ayrıca kontrol et.

**Ayşe'nin ana çalışma dosyası bundan sonra .kanguen-seeded.json dosyasıdır.** Açıklamaları ve diğer seed alanlarını kaynakla karşılaştırıp düzelt; field_status_map durumlarını kanıta göre güncelle; birincil kaynak, errata ve açık REVIEW kararlarını ekle.

### D. Resmi errata ve birincil kaynak kanıtını tamamla

Tam ve bağlayıcı prosedür: [Nihai 2014 Büyü Araştırma ve Typed-Effect Üretim Hattı](../research/FINAL_2014_SPELL_RESEARCH_WORKFLOW.md).

Her batch için önce:

~~~bash
python SPELLS/tools/spell_batch_builder.py research fetch-authorities
python SPELLS/tools/spell_batch_builder.py research audit-authorities --input SPELLS/workpacks/drafts/batch-011-level-1.kanguen-seeded.json --output SPELLS/workpacks/drafts/batch-011-level-1.authority-audit.json
python SPELLS/tools/spell_batch_builder.py research apply-authority-audit --input SPELLS/workpacks/drafts/batch-011-level-1.kanguen-seeded.json --audit SPELLS/workpacks/drafts/batch-011-level-1.authority-audit.json --output SPELLS/workpacks/drafts/batch-011-level-1.authority-seeded.json
~~~

PHB/XGE/SCAG kaynak kitabına göre ilgili resmi errata PDF'si, mevcut konsolide PHB/XGE sayfası, güncel Sage Advice ve SRD 5.1 taranır. Resmi kaynaklar hash-pinned gelir. Eşleşme bulunmaması "errata yok" anlamına gelmez; hiçbir sonuç otomatik olarak kural değişikliğine dönüştürülmez.

Basılı birincil kaynak için araştırmacının yasal yerel PDF kopyasını özel cache'e indeksle:

~~~bash
python SPELLS/tools/spell_batch_builder.py research index-primary --book PHB --pdf "C:\DND\Player-Handbook-2014.pdf" --printing "PHB 2014, sahip olunan baskı"
python SPELLS/tools/spell_batch_builder.py research index-primary --book XGE --pdf "C:\DND\Xanathars-Guide-2017.pdf" --printing "XGE 2017, sahip olunan baskı"
python SPELLS/tools/spell_batch_builder.py research audit-primary --input SPELLS/workpacks/drafts/batch-011-level-1.authority-seeded.json --output SPELLS/workpacks/drafts/batch-011-level-1.primary-page-audit.json
~~~

Araştırmacı PDF sayfasını gerçekten açıp başlığın büyünün birincil kural girişi olduğunu denetler. Sonra her büyü için doğru PDF sayfası ve envanterdeki gerçek basılı sayfa numarasıyla attest eder:

~~~bash
# İlk büyü için authority-seeded girdisini kullan
python SPELLS/tools/spell_batch_builder.py research attest-primary --input SPELLS/workpacks/drafts/batch-011-level-1.authority-seeded.json --spell-id magic_missile --book PHB --printed-page 257 --pdf-page AUDIT_PRIMARY_RAPORUNDAKI_PDF_SAYFASI --confirm-page-inspected --output SPELLS/workpacks/drafts/batch-011-level-1.primary-attested.json

# Sonraki her büyüde primary-attested dosyasını hem input hem output olarak kullan;
# --force yalnız bu kontrollü kümülatif güncelleme için gereklidir.
python SPELLS/tools/spell_batch_builder.py research attest-primary --input SPELLS/workpacks/drafts/batch-011-level-1.primary-attested.json --spell-id purify_food_and_drink --book PHB --printed-page 270 --pdf-page PDF_SAYFASI --confirm-page-inspected --output SPELLS/workpacks/drafts/batch-011-level-1.primary-attested.json --force
~~~

PDF sayfası audit-primary çıktısından alınır; örnekteki yer tutucu doğrudan komuta yazılmaz. Normalde basılı sayfa envanter locator'ıyla uyuşmalıdır. Farklı baskı/yeniden basım için gerçek sayfa ayrıca doğrulandıysa --allow-page-override verilebilir; araç hem locator farkını hem gerçek sayfayı REVIEW notuna kaydeder. Attestation, özel PDF hash'i ve basılı sayfayı primary_rule kaydına ekler. İnsan incelemesi bayrağı verilmeden kaynak verified olamaz. Kaynak onayı büyünün tamamını verified yapmaz; errata yorumu ve typed effect incelemesi ayrıdır.

### E. Typed effect'leri tariflerle, tüm batch için tek seferde kur

~~~bash
python SPELLS/tools/spell_batch_builder.py research research-dossier --input SPELLS/workpacks/drafts/batch-011-level-1.primary-attested.json --authority-audit SPELLS/workpacks/drafts/batch-011-level-1.authority-audit.json --output SPELLS/workpacks/drafts/batch-011-level-1.research-dossier.json
python SPELLS/tools/spell_batch_builder.py research effect-recipes
~~~

Dossier Kanguen mekanik ipuçlarını, resmi kaynak arama sonuçlarını ve mevcut canonical batch'lerdeki aynı kind örneklerini listeler. Kanguen hasar/savingThrow etiketi effect değildir; örneğin hasar olup spell attack olmaması mümkündür. Magic Missile için bu ayrım korunur.

Ayşe, 2014 birincil metni ve errata'yı okuyup gerçek effect parametrelerini hazırlar. Tercih edilen tek dosya formatı:

- spells[]: batch içindeki her büyü için bir grup;
- her grupta spell_id ve effects[];
- her effect'te effect_id, recipe, source_ids, tam target, açık trigger.event_type/actor_role/activation ve recipe'nin zorunlu fields değerleri.

Ardından tek komutla bütün batch'i oluştur:

~~~bash
python SPELLS/tools/spell_batch_builder.py research compose-effects --input SPELLS/workpacks/drafts/batch-011-level-1.primary-attested.json --params SPELLS/workpacks/drafts/batch-011-level-1.effects.params.json --output SPELLS/workpacks/drafts/batch-011-level-1.effects-composed.json
~~~

Bu araç target/conditions iskeletini kurar; trigger.event_type/actor_role/activation değerlerini araştırmacıdan açıkça ister; her effect'i schema 1.2.0 ile doğrular ve source ID'lerini note'a bağlar. Zar, hedef, menzil, save, başarı/başarısızlık, süre, scaling, istisna veya effect türü uydurmaz. Bütün spell gruplarının effect'leri geçmeden çıktı dosyası yazmaz. Tek effect için eski compose-effect komutu da kullanılabilir.

Varsayılan olarak primary_rule kaynağı verified=true olmalıdır. Henüz primary attest tamamlanmadan taslak deneniyorsa açıkça --allow-unverified-source kullanılabilir; bu taslak canonical kabul edilmez.

### F. Automation eşlerini otomatik üret

~~~bash
python SPELLS/tools/spell_batch_builder.py scaffold-automation --input SPELLS/workpacks/drafts/batch-011-level-1.effects-composed.json --output SPELLS/workpacks/drafts/batch-011-level-1.paired.json
~~~

Araç her effect ID için automation satırı açar; mevcut tamamlanmış satırları korur. Tier, otomatik adımlar, girdiler ve gerçek GM kararları Ayşe tarafından kaynak kuralına göre tamamlanır. Tier yalnız kuralın deterministikliğini sınıflandırır; uygulama kodunun henüz bulunmaması C tier nedeni değildir.

### G. Finalize ve canonical validation

~~~bash
python SPELLS/tools/spell_batch_builder.py finalize --workpack SPELLS/workpacks/drafts/batch-011-level-1.authoring.json --input SPELLS/workpacks/drafts/batch-011-level-1.paired.json --output SPELLS/batches/batch-011-level-1.json
~~~

Finalizer artık **araştırma aracı kanıtını da zorunlu tutar**: primary_rule yerel indekslenmiş PDF'nin SHA-256 + PDF sayfa + basılı sayfa attestasyonunu taşımalı; errata kaynağı `apply-authority-audit` rapor makbuzuyla bağlanmalı; her typed effect için `compose-effects` tarafından yazılmış, primary_rule source ID'sine bağlı tam bir kompozisyon notu bulunmalıdır. Bu kanıtlar yoksa Ayşe'nin manuel JSON yazıp aracı atlayarak canonical dosya üretmesi engellenir.

Ayrıca placeholder kalmışsa, 20 alan/kanıt haritası eksikse, effect/automation ID eşleşmesi bozuksa, en az bir SHA-pinned resmi errata kaynağı yoksa veya schema 1.2.0 geçmezse canonical dosya yazmaz. Bir büyü birden fazla ayrı resmi errata kaynağı taşıyabilir; tüm errata kaynakları hash-pinned olmalıdır.

Önemli: prepare çıktıları üzerine yazılmaz. Yeni aşamaların her birine ayrı çıktı dosyası ver. --force yalnız dosyayı bilinçli olarak yenilemek istediğinde kullanılmalı.

## Otomasyonun sınırı ve doğrulama

Nihai ayrıntılı işlem sırası ve örnek komutlar: [FINAL_2014_SPELL_RESEARCH_WORKFLOW.md](../research/FINAL_2014_SPELL_RESEARCH_WORKFLOW.md).

Araç resmi kaynakları hash-pinned indirir, büyü adlarını resmi errata/Sage Advice/SRD kaynaklarında arar, kullanıcının yasal yerel PDF'inde primary page adayları üretir, insan onayıyla primary source satırını doğrular, typed effect iskeletini şema-valid parametrelerden oluşturur ve bütün batch'in effect'lerini tek dosyada atomik şekilde yazar. Her effect için automation eşini üretir.

Araç birincil kitap sayfasının doğru ilk/kanonik basım olduğunu kendiliğinden hükme bağlamaz; errata metnini otomatik uygulamaz; Kanguen etiketinden save/attack/auto-hit/başarı/başarısızlık/target/scaling tahmin etmez; A/B/C/D tier'ını uydurmaz. Bunlar kaynak ve bağlam değerlendirmesidir. Sayfa eşleşmesini araştırmacı PDF'yi açıp kontrol etmeli; typed-effect parametrelerini 2014 kural cümlesine göre doldurmalıdır. No direct-name errata match asla "errata yok" kararı değildir.

Kaynak snapshot hash'i değişirse --force ile körlemesine yenileme yapma. Yeni resmi sürümü kontrol et, source registry hash'ini ve doğrulama tarihini inceleyerek güncelle. Tam PHB/XGE/SCAG PDF'leri ve çıkarılmış metinler hiçbir şekilde Git/PR içine eklenmemeli; yalnız ignored local cache içinde kalmalı.

Her batch sonunda:
~~~bash
python SPELLS/tools/test_spell_batch_builder.py
python SPELLS/tools/test_spell_research_engine.py
python SPELLS/tests/validate_spell_batches_schema.py
python SPELLS/tests/validate_spell_batch_0XX_levelN.py
~~~

Son validator dosya adı ilgili batch için oluşturulacak gerçek dosyayla değiştirilir. Genel CI ayrıca resmi source research, erişim parity, effect/automation parity ve schema kontrollerini çalıştırır.

## Görev

Büyü araştırması devam ediyor. Batch 010 teslimatı bitmiş olsa da katalog tamamlanmadı. 1. seviye 72 büyünün 56'sı kanonik kayıtlarda; aşağıdaki 16 büyü henüz batch 008–010 içinde bulunmuyor. Bunları iki ayrı 8 kayıtlı batch olarak tamamla. Ardından ortak üretim aracını zorunlu kullanarak seviye 2'ye geç ve sonraki seviyelerde 5–10 büyülük mekanik aileleri halinde devam et.

## Batch 011 — 1. seviye, ilk sekiz kalan kayıt

Dosyalar:
- `SPELLS/batches/batch-011-level-1.json`
- `SPELLS/tests/validate_spell_batch_011_level1.py`

| ID | Büyü | Birincil envanter kaynağı / sayfa | Doğrudan sınıf listeleri |
|---|---|---|---|
| `magic_missile` | Magic Missile | PHB 257 | Sorcerer, Wizard |
| `purify_food_and_drink` | Purify Food and Drink | PHB 270 | Cleric, Druid, Paladin |
| `ray_of_sickness` | Ray of Sickness | PHB 271 | Sorcerer, Wizard |
| `searing_smite` | Searing Smite | PHB 274 | Paladin |
| `silent_image` | Silent Image | PHB 276 | Bard, Sorcerer, Wizard |
| `sleep` | Sleep | PHB 276 | Bard, Sorcerer, Wizard |
| `snare` | Snare | XGE 165 | Druid, Ranger, Wizard |
| `speak_with_animals` | Speak with Animals | PHB 277 | Bard, Druid, Ranger |

## Batch 012 — 1. seviye, son sekiz kayıt

Dosyalar:
- `SPELLS/batches/batch-012-level-1.json`
- `SPELLS/tests/validate_spell_batch_012_level1.py`

| ID | Büyü | Birincil envanter kaynağı / sayfa | Doğrudan sınıf listeleri |
|---|---|---|---|
| `tasha_s_hideous_laughter` | Tasha's Hideous Laughter | PHB 280 | Bard, Wizard |
| `tenser_s_floating_disc` | Tenser's Floating Disc | PHB 282 | Wizard |
| `thunderous_smite` | Thunderous Smite | PHB 282 | Paladin |
| `thunderwave` | Thunderwave | PHB 282 | Bard, Druid, Sorcerer, Wizard |
| `unseen_servant` | Unseen Servant | PHB 284 | Bard, Warlock, Wizard |
| `witch_bolt` | Witch Bolt | PHB 289 | Sorcerer, Warlock, Wizard |
| `wrathful_smite` | Wrathful Smite | PHB 289 | Paladin |
| `zephyr_strike` | Zephyr Strike | XGE 171 | Ranger |

## Zorunlu kaynaklar ve baseline dosyaları

Üretime başlamadan önce branch üzerindeki şu dosyaları oku:
1. `SPELLS/schema/spell.schema.1.2.0.json`
2. `SPELLS/inventory/catalogue-inventory-2014-kanguen-1.44.0.json`
3. `SPELLS/inventory/canonical-backlog-2014.json`
4. `SPELLS/batches/batch-008-level-1.json`
5. `SPELLS/batches/batch-009-level-1.json`
6. `SPELLS/batches/batch-010-level-1.json`
7. `SPELLS/reviews/REVIEW_009_SOURCE_PROVENANCE_2026-12-23.md`
8. `SPELLS/tests/validate_spell_batch_010_level1.py`
9. `.github/workflows/validate-spell-batch-001.yml`
10. `SPELLS/PRODUCTION_PLAN_2014.md`

Başlangıç baseline SHA'ları:
- Schema 1.2.0 blob: `5d2d6ac3769b6025f60da61746d1aae9f0373aaf`
- Batch 009 blob: `b701427f6cc8cd32f706af245e72bc9c685cbf6c`
- Batch 010 blob: `db3c9dab72d9330993e4e15ccdfda5545e91b418`
- Canonical backlog blob: `33db02851c75d13ab51e22dbe98efc76ea849409`

## Her kayıt için kabul koşulları

- Schema 1.2.0 ile **tam 20 üst seviye alan** ve eksiksiz `field_status_map`.
- Kanguen 5eTürkçe 1.44.0 çevirisini referans al; fakat mekanik ve sayfa provenansını yalnız Kanguen açıklamasından varsayma.
- Öncelik basılı 2014 PHB/XGE birincil metnidir. İlgili resmî errata ayrıca kontrol edilmeli ve ayrı `errata` source rolüyle belirtilmeli.
- Kaynak kitabı, gerçek basılı sayfa, yayın/provenans ve varsa yeniden basım farklılıklarını kontrol et. Envanter locator'ı doğrulanmış kaynak sayfası yerine geçmez. Belirsizliği ayrı REVIEW raporuna yaz; kanonik kayıtta sessizce `verified` yapma.
- `access[]` yalnız `inventory.source_class_list_ids` doğrudan sınıf listesi üyeliklerinden üretilecek. Subclass, domain/oath/circle expanded list, always-prepared, race, feat, background veya başka feature grant'leri bu batch'e taşınmayacak.
- Doğrudan sınıf listesi boşsa kayıt uydurma; envanterdeki durumu ve kanıtı raporla.
- Her gerçek oyun olayı/sonuç ayrımı için typed effect üret. Hasar, kurtarma, isabet, hedef, alan, süre, concentration, koşul, movement, upcast, kaynak tüketimi ve bitiş tetiklerini birbirine karıştırma.
- Her effect için aynı `effect_id` ile tam bir automation satırı olmalı. Deterministik işlem ile GM kararı gerektiren kısmı ayır; eksik uygulama kodu yüzünden otomasyon sınıfını düşürme.
- 2014 PHB/XGE metni ve geçerli errata kullanılmalı. 2024, 5.5e ve UA içeriği kesinlikle dahil edilmeyecek.
- Batch 008, 009 ve 010 dosyaları, mevcut testleri ve korunan baseline'lar değiştirilmeyecek.
- Her batch için ayrı mekanik regresyon doğrulayıcısı yaz; exact mechanics assertions ekle. Genel validator'ın tüm batch'leri kapsadığını da doğrula.
- Workflow'a iki validator adımını ekle. Workflow mevcut testleri ve korunan baseline kontrollerini çalıştırmaya devam etmeli.
- Değişiklikleri yalnız `research/spell-library` üzerinde commit et. `main` ve PR merge işlemi yok.

## Seviye 1 sonrası devam

Batch 011 ve 012 tamamlandıktan sonra:
1. `canonical-backlog-2014.json` ile mevcut tüm batch kayıtlarını karşılaştır; 1. seviye için 72/72 kanonik kapsama doğrula.
2. Seviye 2'deki 71 kaydı aynı kaynak/çeviri/errata/effect/automation kalitesiyle 5–10 kayıtlı batch'lere ayır. Uygun mekanik aileleri üzerinden Batch 013+ olarak devam et.
3. Ardından seviye 3–9'a geç. Seviye 2–9 araştırmasını tek seviyenin bitmesine bağımlı kılmadan sürdürebilirsin.
4. Feature-based erişim (subclass/always-prepared/race/feat) ayrı denetim işidir. `SPELLS/inventory/level-01-access-audit-schema-gap.md` ile belirtilen şema engeli Kamil tarafından çözülmeden bu erişimleri kanonik `access[]` içine ekleme. Eksik Kanguen subclass satırlarını erişim yokluğu kanıtı sayma.
5. Her teslimatta hangi spell ID'lerinin bittiğini, kaynak belirsizliklerini, CI run ID/sonuçlarını ve yeni HEAD SHA'sını raporla.

## Teslimat raporu formatı

Her batch sonunda:
- Eklenen dosyalar ve commit SHA
- Spell ID listesi ve kayıt sayısı
- JSON Schema ve tam 20 alan/status-map sayımı
- Direct class-list parity
- Effect/automation birebir eşleşme ve toplam adet
- Mekanik regresyon kapsamı
- Açık REVIEW kararları
- Canonical workflow ve access schema workflow gerçek Actions run ID/sonuçları
- Korunan baseline dosyalarının değişmediğinin doğrulaması

**Bu çalışma paketi görev talimatıdır; kendisi kanonik spell verisi değildir.**

---

## Batch 013 completion update — second-level first eight (2026-12-24)

The assigned Batch 013 set is now defined from the current canonical backlog: Aganazzar's Scorcher, Aid, Alter Self, Animal Messenger, Arcane Lock, Augury, Barkskin and Beast Sense. The backlog IDs, books, page locators and direct class-list IDs are re-read by the builder; no class list or page is inferred from a prose task comment.

The research-stage pipeline now uses, in order:
1. spell_batch_builder.py prepare --level 2 --batch-id batch-013-level-2 --ids ...
2. spell_batch_builder.py hydrate against SHA-pinned Kanguen 1.44.0 PHB/XGE inputs.
3. spell_batch_builder.py research audit-authorities, apply-authority-audit and research-dossier.
4. build_batch_013_research_workpack.py to author the researched 2014 spell fields and typed mechanics.
5. compose_batch_effects.py prepare, spell_batch_builder.py research compose-effects --allow-unverified-source, and compose_batch_effects.py merge.
6. validate_spell_batch_013_level02_research_drafts.py for positive and negative mechanics regressions.

Batch 013 is designed for 10 typed effects and 10 effect-specific automation entries. Alter Self's three options are independent effects; Aquatic option switching is an action, and Change Appearance expressly preserves game statistics; clothing/equipment transformation is not defined by the spell text and is not automated. The six required negative vectors reject: Aganazzar DEX→CON substitution; a 2024 Animal Messenger CHA save; Barkskin AC 17; Aid as temporary HP; unconsumed Arcane Lock gold dust; and Augury without DM-selected omens.

Important manual-review flags remain explicit:
- Aganazzar's Scorcher: XGE p.150 is the backlog/reprint locator; EEPC source attribution on the digital spell card must be reconciled to the owned XGE printing.
- Animal Messenger: do not import the 2024 saving throw into the 2014 record.
- Barkskin: retain the 2014 AC 16 floor; current Sage Advice AC 17 language is treated as a version conflict.
- Beast Sense: verify the special-senses and caster blinded/deafened clause against PHB 2014 p.217.

Do not run canonical finalize. PHB 2014 and XGE 2017 PDFs must be privately indexed and each printed page manually attested first. Batch 011–012 remain unmodified; all 24 primary attestations across 011–013 remain pending until that source step is completed.

Actual Actions run links and exact tested HEAD will be recorded after CI completes.


## Batch 013 final CI and exact branch state (2026-12-24)

- Code tested HEAD: `2064b071d0913f5ec054ff6f53aa466cc037eca7`.
- Canonical/research Actions: [Run #155 SUCCESS](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51503775182); access/proposal: [SUCCESS](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51503775030).
- Current branch HEAD: `49da88a63f3a3b824e7293886b318eed5df2044b`, the successful workflow's generated-artifact commit.
- Batch 013: 8/8 identity, 10 effects, 10 matching automation rows, 10 composer receipts, schema 10/10, mechanics 8/8, negative mutations rejected 6/6.
- Shared tools: builder 17/17; composer adapter 4/4; research engine 21/21. Existing regression suites passed, including SRD crosswalk 27/27.
- All 24 primary PDF attestations across Batches 011–013 remain pending. No canonical spell batch was finalized. PR #2 remains open / Draft / unmerged.
