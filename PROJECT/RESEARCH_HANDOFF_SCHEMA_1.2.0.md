# GM MASASI | MAIN DEVELOPER TECHNICAL HANDOFF
## Schema 1.2.0 access model proposal

**Audience:** Main Developer GPT  
**Prepared:** 2026-12-20  
**Repository:** RazielSekai/gm-masasi-cloud  
**Branch:** research/spell-library  
**PR:** #2  
**Decision source:** PR comment 7879315135  
**Status:** Proposal delivered for review; schema is NOT approved; PR remains draft.

---

## 1. Görevin Amacı

PR #2 comment 7879315135 kapsamında 1.2.0 veri modeli önerisini hazırlamak; 43 cantrip envanterinin PHB 2014, XGE ve SCAG ile sınırlı kalmasını sağlamak; özellik erişimlerini ayrı ve sürümlü bir katalogda modellemek; gerçek JSON Schema ve özel anlamsal doğrulamaları birbirinden ayırarak çalıştırmak.

## 2. Mevcut Durum

- PR #2 open / draft / not merged.
- Ana dal: main.
- Araştırma dalı: research/spell-library.
- Şema 1.1.0 dosyası korunmuştur: SPELLS/schema/spell.schema.json.
- Yeni dosya SPELLS/schema/spell.schema.1.2.0.proposal.json yalnızca öneridir.
- Feature registry veri sürümü 1.0.0'dır.
- Envanter 43 cantrip'tir: PHB 27, XGE 12, SCAG 4.
- Son başarılı Actions snapshot'ı: commit d20a6606096210110806a74258d74e76ee39bf81.
- Actions run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50573825151
- Run sonucu: success.
- 43 kanonik büyü kaydı üretilmemiştir.

## 3. Kapsam ve Sınırlar

Yapılan kapsam:
- Şema 1.2.0 önerisi.
- Irksal sabit grant ve ırksal liste seçimi.
- Kaynak sınıf büyü listesi ile karakter açısından oluşan büyü sınıf kimliği ayrımı.
- Büyü yapma yeteneğinin ayrı modellenmesi.
- Belirli sınıf listeleri, herhangi bir sınıf listesi ve çoklu seçim.
- Seçim sayısı, seviye ilerlemesi, zorunlu büyü ve filtre kuralları.
- Özellik erişimlerinin sürümlü registry dosyasına ayrılması.
- Olumlu/olumsuz JSON Schema ve özel anlamsal testler.

Kapsam dışı:
- 43 tam canonical spell record.
- Ana uygulamanın HTML/JS dosyaları.
- Runtime adapter veya UI geliştirmesi.
- PR birleştirmesi.
- Şema onayı.

## 4. Teknik Bulgular ve Gerekçeler

### Üç ayrı kimlik

Model üç kavramı birbirinden ayırır:

1. eligible_list_mode + eligible_list_class_ids[]: Büyünün hangi sınıf büyü listesinden seçilebildiği.
2. spell_class_identity: Seçilen/edinilen büyünün karakter için hangi sınıf büyüsü sayıldığı.
3. casting_ability: Bu özellik yoluyla büyüyü yaparken kullanılacak yetenek.

Örnekler:
- Nature Domain: Druid listesi kaynak; Cleric spell identity.
- Arcana Domain: Wizard listesi kaynak; Cleric spell identity.
- Pact of the Tome: her seçim farklı sınıf listesi kullanabilir; sonuç Warlock spell identity.
- High Elf: Wizard listesi kaynak; Intelligence.
- Death Domain Reaper: herhangi bir liste + Necromancy filtresi; resulting spell identity unresolved kalır.
- Eldritch Knight/Arcane Trickster: Wizard listesi kaynak; casting ability owner subclass spellcasting üzerinden çözülür.
- Arcane Trickster: Mage Hand zorunlu seçimdir.

### Erişim modelleri

- specific_class_lists: benzersiz, boş olmayan canonical class ID listesi.
- any_class_list: class ID array boş, anlamı explicit mode alanındadır.
- same_selected_list_for_all_choices: tüm seçimler tek seçilmiş sınıf listesine bağlı.
- independent_list_per_choice: her seçim farklı listeden gelebilir.
- Irksal seçim scope=race + access_type=feature_choice; sabit ırksal grant scope=race + access_type=racial.
- Sabit grant ve seçim ayrı grant_type olarak tutulur.

## 5. Yapılan Değişiklikler

Oluşturulan / güncellenen dosyalar:

- SPELLS/schema/spell.schema.1.2.0.proposal.json
- SPELLS/schema/access-feature.schema.1.0.0.json
- SPELLS/access-features.json
- SPELLS/schema/README-1.2.0-proposal.md
- SPELLS/examples/access-model-examples.1.2.0.json
- SPELLS/tests/access-model-cases.1.2.0.json
- SPELLS/tests/validate_json_schema_1_2_0.py
- SPELLS/tests/validate_access_semantics_1_2_0.py
- SPELLS/tests/requirements-validation.txt
- .github/workflows/validate-spell-access-proposal-v2.yml
- SPELLS/level-00/SOURCE_VERIFICATION_PLAN.md
- PROJECT/PROJECT_STATE.md

Eski ve yinelenen v1 workflow kaldırılmış, v2 doğrulama workflow'u korunmuştur.

Feature registry 14 kaydı içerir:
1. Eldritch Knight cantrip seçimi.
2. Arcane Trickster cantrip seçimi.
3. Circle of the Land bonus cantrip.
4. Nature Domain / Acolyte of Nature.
5. Light Domain bonus cantrip.
6. Arcana Domain / Arcane Initiate.
7. Pact of the Tome.
8. Death Domain / Reaper.
9. High Elf cantrip.
10. Drow Magic.
11. Tiefling Infernal Legacy.
12. Forest Gnome Natural Illusionist.
13. Magic Initiate (2014).
14. Spell Sniper (2014).

Source locator düzeltmeleri:
- Arcana Domain / Arcane Initiate: SCAG p. 125 (p. 106 değildi).
- High Elf cantrip: PHB p. 23.

## 6. Veri ve Şema Uyumluluğu

- Canonical spell record üst düzey alanları 20 olarak korunmuştur.
- 1.1.0 şema dosyası değiştirilmemiştir.
- 1.2.0 access row tek eligible_list_class_id yerine eligible_list_mode + eligible_list_class_ids[] kullanır.
- feature_id registry foreign-key gibi kullanılır.
- SPELLS/access-features.json registry sürümü 1.0.0'dır.
- Registry selection count, progression, list binding, filters, mandatory spell IDs, spell_class_identity, casting_ability, owner route ve kaynak provenansını tutar.
- Character-specific seçilmiş büyüler registry veya global catalogue içine yazılmaz; uygulama persistence katmanında tutulmalıdır.
- Bu proposal adapter tarafından henüz kabul edilmemiştir. Runtime mapping uygulandı iddiası yoktur.

## 7. Otomasyon ve Olay Modeli

Bu görevde yeni spell effect/automation kayıtları üretilmedi. Şema 1.1.0'daki mevcut typed trigger/target ve A/B/C/D yaklaşımı değiştirilmeden bırakıldı. 1.2.0 önerisi erişim modelini genişletir.

Eksik uygulama kodu bir özelliği GM kararı yapmaz. Bu kural korunur. Ana geliştirici adapter'ın canonical access[], effects[] ve automation[] referanslarını lossless taşımasını değerlendirmelidir.

## 8. Kaynak ve Kanıt

Kaynak katmanları:
- primary_rule: basılı 2014 kural kitabı.
- translation_reference: Kanguen 5eTürkçe 1.44.0.
- errata: resmî düzeltme.
- rules_clarification: resmî açıklama.

Büyü envanteri yalnızca PHB/XGE/SCAG'tır. Access feature kaynağı başka resmî 2014 kitaplardan gelebilir; örneğin Death Domain Reaper için DMG p. 96.

Önemli kaynaklar:
- PHB Errata: https://www.dndbeyond.com/sources/dnd/sae/players-handbook-2014
- SCAG Errata: https://www.dndbeyond.com/sources/dnd/sae/sword-coast-adventurers-guide
- 2014 Sage Advice Compendium: https://www.dndbeyond.com/sources/dnd/sac/sage-advice-compendium

Kanguen blob SHA değerleri korunmuştur:
- PHB: 770575ed2a44c7d1330b597459cb7b3fb348833b
- XGE: 4e941ed1697a619e0cb3f84ca7eebca2c4296190
- SCAG: 798b33b014da8bf0f6f36eaf321e0264c50bfdbf

## 9. Test ve Doğrulama Sonuçları

### Gerçek JSON Schema doğrulaması

GitHub Actions run 50573825151, checked-out SHA d20a6606096210110806a74258d74e76ee39bf81, conclusion success.

- Draft 2020-12 schema meta-validation: 2/2 PASS.
- Feature registry: 14 kayıt, PASS.
- Access examples: 14/14 PASS.
- Access fixture: 14 positive + 10 negative = 24/24 expected outcomes PASS.

### Özel anlamsal doğrulama

- Selection vectors: 13/13 expected outcomes PASS (6 positive, 7 negative).
- Registry reference/owner vectors: 3/3 expected outcomes PASS.
- Inventory boundary 43 entries.
- Selected spell must belong to selected class list.
- Owner route, source/result identity, casting ability, list binding, filters, mandatory spell IDs, counts and progression checks PASS.

Workflow link:
https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50573825151

Bu kontroller veri/şema testleridir. Application runtime/integration testi değildir.

## 10. Riskler ve Açık Sorunlar

- Şema 1.2.0 yalnızca proposal; Main Developer onayı yok.
- Death Domain Reaper resulting spell-class identity bilerek unresolved.
- Feature registry 14 bilinen erişim yolu içerir; bu, her olası ırk, feat, subclass veya özel özellik yolunun tüm kaynaklardan tüketildiği anlamına gelmez.
- Source locator'lar canonical batch üretiminden önce basılı kitap/errata üzerinde son kez doğrulanmalı.
- Magic Initiate registry kaydı bu 43-cantrip görevinin iki cantrip seçim kısmını kapsar; feat'in 1. seviye spell seçimi bu envanter kapsamı dışındadır.
- Schema tests are not runtime adapter tests.
- Canonical 43 büyü kaydı üretilmemiştir.

## 11. GitHub ve Teslimat Bilgileri

- Repo: https://github.com/RazielSekai/gm-masasi-cloud
- Branch: research/spell-library
- PR: https://github.com/RazielSekai/gm-masasi-cloud/pull/2
- Main Developer decision: https://github.com/RazielSekai/gm-masasi-cloud/pull/2#issuecomment-7879315135
- Validation run: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/50573825151
- Handoff report: PROJECT/RESEARCH_HANDOFF_SCHEMA_1.2.0.md
- PR remains open/draft/not merged.

## 12. Ana Geliştiriciden Beklenen İşlemler

1. Schema 1.2.0 proposal and feature-registry schema/data review.
2. Confirm eligible_list_mode / eligible_list_class_ids[] runtime shape.
3. Confirm lossless distinction between originating list, resulting spell class, and casting ability.
4. Confirm registry foreign-key resolution and persistence boundary for selected spells.
5. Review all 14 access feature records and source locators, especially Arcana Domain, Nature Domain, Reaper, and feat access.
6. Confirm Spell Sniper and Magic Initiate selection semantics against 2014 text.
7. Confirm whether any additional feature paths need to be included before canonical authoring.
8. Report required changes on PR #2.

## 13. Onay ve Karar Kapısı

Schema 1.2.0 is not approved. Successful JSON Schema tests do not constitute business/adapter approval.

Do not produce the 43 canonical records until the Main Developer explicitly accepts:
- the schema proposal;
- the registry schema and record shape;
- the adapter boundary;
- the feature-access semantics.

Do not merge the PR.

## 14. Sonraki İşlem ve Devir Durumu

Main Developer reviews the 1.2.0 proposal and registry. After explicit approval:
1. Resolve any requested schema/registry revisions.
2. Revalidate actual JSON Schema and custom semantics.
3. Begin canonical 43 records in 5–10-record batches (maximum 15).
4. Keep each batch source-verified and independently validated.
5. Hand off canonical JSON batches for Main Developer integration and runtime tests.

Until approval: only source verification, schema/registry QA and documented proposal revisions.

## 15. Değişmez Çalışma Kuralları

- Work only on research/spell-library.
- Do not edit application HTML/JS.
- Do not treat schema 1.2.0 as accepted.
- Do not produce 43 complete spell records before explicit approval.
- Do not merge PR #2.
- Keep PHB 2014/XGE/SCAG as the spell inventory boundary.
- Keep other official 2014 books as possible access-feature evidence only.
- Keep official rules, errata, translation and interpretation separate.
- Do not claim runtime tests where only data/schema tests ran.
- Report proposal, implementation and verified outcome distinctly.
