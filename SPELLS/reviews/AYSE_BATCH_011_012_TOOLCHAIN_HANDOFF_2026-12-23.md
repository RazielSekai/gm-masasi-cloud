# Ayşecik Batch 011–012 / ortak araştırma aracı — durum ve devir notu

**Tarih:** 2026-12-23  
**Repository:** `RazielSekai/gm-masasi-cloud`  
**Branch:** `research/spell-library`  
**Bu devir notundan hemen önceki dokümantasyon HEAD:** `566a054cac7f82c4baca75b2e34a146687853fa8`  
**Kod ve testlerin son doğrulandığı HEAD:** `35f36ad001194d7f7f2f6e44a229ec388223fcc3`  
**PR #2:** açık / Draft / unmerged; base `main`. Merge/deploy yok.

## 1. Gelen durum notunun uzlaştırılması

Önceki durum notundaki başlangıç SHA `48616ad4c4b5d4f0d953cef3f7b814c07e7e9630` idi. Bu SHA artık güncel değildir. PR #2'nin çalışma dalı güncel HEAD'e ilerlemiştir.

Envanterin güncel branch'te yeniden karşılaştırılması:
- Birinci seviye toplam: 72 büyü.
- Canonical kayıtlar: 56.
- Kalan: 16.
- Batch 011: 8 büyü.
- Batch 012: 8 büyü.

## 2. Branch'e eklenen başlangıç dosyaları

Batch 011:
- `SPELLS/workpacks/drafts/batch-011-level-1.authoring.json`
- `SPELLS/workpacks/drafts/batch-011-level-1.draft-batch.json`

Batch 012:
- `SPELLS/workpacks/drafts/batch-012-level-1.authoring.json`
- `SPELLS/workpacks/drafts/batch-012-level-1.draft-batch.json`

Bu dosyalar schema 1.2.0 için 20 alanlı authoring taslaklarıdır; henüz canonical spell kayıtları değildir. Dört dosyanın inventory ID, doğrudan sınıf listesi, field-status ve dosya sözleşmesi CI'da test edilir.

## 3. Ortak araç ve katı finalizer kapısı

Zorunlu tek CLI girişi: `SPELLS/tools/spell_batch_builder.py`. Kaynak ve effect araştırması bu aracın `research` alt komutlarıyla çağrılan `SPELLS/tools/spell_research_engine.py` üzerinden yapılır.

Finalizer şu delilleri arar:
- Yerel, yasal PHB/XGE PDF'sinden SHA-256 + Git blob SHA + PDF sayfa + basılı sayfa ile primary_rule attestasyonu.
- SHA-pinned Kanguen translation_reference.
- SHA-pinned resmî errata PDF satırı ve apply-authority-audit araştırma makbuzu.
- Her effect için tam bir compose-effects makbuzu ve exact primary_rule source ID bağı.
- Birebir effect_id / automation eşleşmesi, eksiksiz 20 alan ve JSON Schema 1.2.0.

Bu kontrolleri geçmeyen JSON canonical dosya olarak yazılamaz. Eski ayrı Spell Factory aracı bu görev için seçili araç değildir.

Bağlayıcı ayrıntılar:
- `SPELLS/workpacks/AYSE_NEXT_WORKPACK_BATCH_011_012_LEVEL1_AND_LEVEL2_PLUS.md`
- `SPELLS/research/FINAL_2014_SPELL_RESEARCH_WORKFLOW.md`

## 4. Son doğrulanmış testler

Kod/test HEAD `35f36ad001194d7f7f2f6e44a229ec388223fcc3` üzerinde:
- Builder testleri: 17/17 PASS; Batch 011/012 workpack assertion dahil.
- Canonical mevcut kayıtlar: 99/99 exact 20-field + status-map PASS.
- Direct class-list parity: 99/99 PASS.
- Effect/automation parity: 193/193 PASS.
- Backlog inventory parity: 417/417 PASS.
- Kanguen import/audit workflow: SUCCESS.
- Access schema workflow: SUCCESS.
- Canonical batch workflow: SUCCESS.

Research engine HEAD `16c3bc6d3d1388227cde181818c84fd42c6cb376` üzerinde:
- Research engine unit tests: 20/20 PASS.
- Resmî PHB/XGE/SCAG named-errata regression: 4/4 PASS.
- Tek typed-effect compose: PASS.
- Fireball multi-effect: 2/2 PASS.
- Batch-wide multi-spell composition: 3/3 effect, 2/2 spell PASS.
- Source research CI: SUCCESS.

GitHub Actions:
- Canonical batch: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51320475080
- Kanguen import: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51320475222
- Access schema: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51320475085
- Research engine: https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51320426317

Son iki dokümantasyon commit'i araç kodunu değiştirmemiştir; dolayısıyla test edilen kod SHA `35f36ad...` güncel araç kodudur.

## 5. Ayşecik'e gönderilen yeni komut

PR #2 conversation comment ID: `7990777967`.

Yorum doğrudan Ayşecik'e Batch 011 ve Batch 012'nin bütün 16 büyüsünü tamamlamasını emreder. Komut:
- yalnız ortak builder ve research engine'i kullanır;
- PHB ve XGE birincil kaynakları için yerel PDF indeks/attestation ister;
- errata/Sage Advice resmi audit ve kaynak hash'lerini ister;
- batch başına tek dosyada tüm effect'leri atomik biçimde compose ettirir;
- automation, finalize, özel mekanik testleri ve CI teslimatı ister;
- 2024/5.5e/UA, schema değişikliği, eski batch mutasyonu, main ve merge işlemlerini yasaklar.

PR comment: https://github.com/RazielSekai/gm-masasi-cloud/pull/2#issuecomment-7990777967

## 6. Henüz yapılmamış işler — tamamlandı diye raporlanmamalı

- Batch 011 canonical JSON henüz yok.
- Batch 012 canonical JSON henüz yok.
- 16 büyünün tek tek 2014 birincil kaynak/errata incelemesi henüz tamamlanmadı.
- Yerel kullanıcı PHB/XGE PDF'leri henüz indekslenmedi.
- Effect params, typed effects ve automation henüz bu 16 büyü için yazılmadı.
- Batch 011/012 mekanik regresyon testleri henüz üretilmedi.
- Ayşecik'in yeni komutu uygulayıp teslim ettiği doğrulanmadı.

**Sonraki kapı:** Ayşe'nin teslimatında 16/16 spell ID, kaynak ve REVIEW gerekçeleri, effect/automation eşleşmeleri, Batch 011/012 özel mekanik validator'ları, tüm gerçek Actions run ID'leri ve exact tested HEAD istenmelidir.
