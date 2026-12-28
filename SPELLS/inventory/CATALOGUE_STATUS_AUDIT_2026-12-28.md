# D&D 5e 2014 Büyü Kataloğu — Kanonik Durum Denetimi

**Denetim tarihi:** 28 Aralık 2026  
**Denetim tabanı:** `34dc69bab263c4a07eb9974758777a4144cb2952`  
**Kapsam:** Kanguen 5eTürkçe 1.44.0 indeksindeki PHB 2014, XGE 2017 ve SCAG 2015 kayıtları. Bu 460 kayıt, bütün resmi 2014 ek kitaplarının eksiksiz kapsandığı iddiası değildir.

## Sonuç

Envanterde 460 benzersiz büyü kimliği bulunuyor. `SPELLS/batches/` altında main dalında bulunan 10 kanonik batch dosyası 99 kaydı kapsıyor. Bu kayıtların 92'si `verified`, 7'si `needs_review`; toplam 193 typed effect ve bunlarla birebir eşleşen 193 automation satırı var.

| Ölçüt | Sonuç |
|---|---:|
| Kanguen indeks envanteri | 460 |
| Kanonik batch dosyalarındaki kayıt | 99 |
| Kaydı `verified` olan | 92 |
| `needs_review` olan | 7 |
| Kanonik typed effect | 193 |
| Eşleşen automation | 193 |
| Henüz kanonik batch'e girmeyen | 361 |

## Seviye bazında kanonik kapsam

| Seviye | Envanter | Kanonik kayıtta | Doğrulanmış | İnceleme bekliyor | Henüz kanonik değil |
|---:|---:|---:|---:|---:|---:|
| 0 | 43 | 43 | 43 | 0 | 0 |
| 1 | 72 | 56 | 49 | 7 | 16 |
| 2 | 71 | 0 | 0 | 0 | 71 |
| 3 | 62 | 0 | 0 | 0 | 62 |
| 4 | 45 | 0 | 0 | 0 | 45 |
| 5 | 58 | 0 | 0 | 0 | 58 |
| 6 | 44 | 0 | 0 | 0 | 44 |
| 7 | 24 | 0 | 0 | 0 | 24 |
| 8 | 22 | 0 | 0 | 0 | 22 |
| 9 | 19 | 0 | 0 | 0 | 19 |
| **Toplam** | **460** | **99** | **92** | **7** | **361** |

Batch kapsamı: 001–007 tüm 43 cantrip; 008 ve 009 25'er birinci seviye büyü; 010 kalan 6 birinci seviye büyüden oluşur.

## Açık kalan yedi kanonik kayıt

| Büyü kimliği | Batch | Açık sebep |
|---|---:|---|
| `absorb_elements` | 008 | Kanguen/XGE p.150 ile Legacy atfındaki EEPC kökeni çelişkisi; basılı birincil sayfa attestasyonu kayıtta yok. |
| `beast_bond` | 008 | Aynı XGE–EEPC kaynak provenansı çelişkisi; birincil sayfa attestasyonu bekliyor. |
| `catapult` | 008 | Aynı XGE–EEPC kaynak provenansı çelişkisi; birincil sayfa attestasyonu bekliyor. |
| `alarm` | 008 | Kanguen 1.44.0 envanterinde doğrulanmış Türkçe ad yok; İngilizce başlık geçici gösterim, `name_tr` kanıtı unknown. |
| `earth_tremor` | 009 | İlk yayın EEPC (2015) p.17, XGE (2017) p.155 yeniden basımı. Araştırma raporu bulguyu açıklıyor ancak kanonik source satırı güncellenmemiş. |
| `ice_knife` | 009 | İlk yayın EEPC (2015) p.19, XGE (2017) p.157 yeniden basımı. Araştırma raporu bulguyu açıklıyor ancak kanonik source satırı güncellenmemiş. |
| `hex` | 009 | Kanguen'de doğrulanmış 2014 Türkçe ad yok. “Nazar” adayı 2024/SRD 5.2 taslak çeviri olduğu için reddedilmiş; İngilizce fallback korunuyor. |

Bu yedi kaydın mekanik effect'leri mevcut olsa da katalog doğrulama durumu `needs_review` olarak kalmalıdır. Kaynak/çeviri kanıtı tamamlanmadan `verified` yapılmamalıdır.

## Eski cantrip kayıtlarındaki provenans uyarısı

Batch 001–003'teki 21 kayıt, `primary_rule` ve `translation_reference` kaynaklarına sahip; ancak ayrı bir `errata` source rolü taşımıyor. Bu 21 kayıt hâlen `verified` olarak işaretli olsa da yeni finalizer standardına göre provenans metaverisi eksiktir. Global validator bu durumu uyarı olarak raporlar; “errata yok” kararı uydurulmamıştır.

Düzeltme, ilgili resmi 2014 PHB errata kaynağının gerçekten incelenip her kayda ayrı, hash-pinned `errata` kaynağı eklenmesiyle yapılmalıdır. Bu metaveri düzeltmesi, ayrıca gerekmedikçe büyü mekaniklerini veya Türkçe açıklamaları değiştirmemelidir.

## Araştırma aşamasında bulunan 24 kayıt

Aşağıdaki dosyalar canonical batch değildir; tamamlanmış araştırma workpack'leridir:

- Batch 011: 8 birinci seviye büyü.
- Batch 012: 8 birinci seviye büyü.
- Batch 013: 8 ikinci seviye büyü.

Bu 24 kaydın tamamında `primary_rule.verified=false`, `page=null` ve `blob_sha=null`. Kaynak ve effect çalışmaları bulunmasına rağmen, kullanıcıya ait PHB 2014/XGE 2017 PDF'lerinin özel ortamda indekslenmesi, ilgili basılı büyü sayfasının manuel incelenmesi ve `attest-primary` makbuzu henüz sağlanmadı. Bu yüzden 24 kayıt da 361 kanonik eksik kaydın içindedir; katalog tamamlanma sayısına eklenmemiştir.

## Erişim kapsamı

Kanonik kayıtlardaki doğrudan sınıf büyü listeleri envanterle birebir karşılaştırılır. Bu, alt sınıf genişletilmiş listeleri, her zaman hazırlanmış büyüler, ırk/hüner seçimleri ve diğer özellik üzerinden kazanılan erişimlerin tamamlandığı anlamına gelmez. 1–9 seviye erişim matrisi bu doğrudan liste/progression ilişkisini 417/417 satırda doğrulayan ayrı bir kontroldür; feature-derived erişim araştırması açık bir iş kalemidir.

## CI kapsamı

Bu denetim sırasında görülen boşluk: `gm-masasi-main-ci.yml` büyü araştırma araçlarının birim testlerini çalıştırıyordu ancak kanonik batch veri doğrulayıcısını ve seviye bazlı mekanik/workpack kabul testlerini çağırmıyordu. `validate-spell-batch-001.yml` ise yalnız `feature/v5-full-integration-20261226` push'larında tetiklenip aynı dalı checkout ediyordu. Bu nedenle veri doğrulamasını ana dala bağlamak için Main CI'ye ayrı kabul adımı eklendi.

## Tekrar üretilebilir doğrulama

`SPELLS/tests/validate_canonical_backlog_status.py`, backlog dosyasını gerçek envanter ve batch kayıtlarından yeniden hesaplar. Ana CI ayrıca ortak schema validator'ı, cantrip/1. seviye mekanik kontrollerini, 011–013 araştırma aşaması kapılarını, erişim ön denetimini ve SRD crosswalk regresyonunu çalıştırır.

**Kural sınırı:** D&D 5e 2014. 2024/5.5e ve Unearthed Arcana kayıtları bu denetime dahil değildir.
