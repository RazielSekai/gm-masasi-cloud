# JSON Şema Revizyonları (geriye uyumlu) — R1…R5

Görev emri: *"Bir teknik eksik görürsen gerekçeli ve geriye uyumlu revizyon öner, sessizce anlam değiştirme."*
Orijinal şemalar `schemas/original/` altında **aynen** saklanır. Revize şemalar `schemas/` altındadır.
`tests/00_harness_and_schemas.test.js` farkı **program ile** doğrular: izin verilen fark kümesi dışındaki her değişiklik testi kırar; orijinal şemaya göre geçerli her örnek belge revize şemada da geçerlidir.

| # | Şema | Değişiklik | Tür | Gerekçe |
|---|------|------------|-----|---------|
| R1 | olay | `eventType`'a `damage_and_condition` ve `effect_applied` eklendi; ikisi için `payload` gereksinimleri | toplamsal | Görev emri bileşik sonucun **tek atomik** uygulanmasını ve `apply_effect` sonucunun dış hedefe uygulanmasını ister; orijinal listede bunlara karşılık gelen olay türü yoktu. Bileşik sonuç iki ayrı olay olsaydı atomiklik/idempotency (tek ledger kaydı) bozulurdu. |
| R2 | savaşçı | `duration.expiresAtRound` (opsiyonel, `integer\|null`) | toplamsal | `rounds`/`turn_*` süreleri için kesin round eşiğini saklar; yoksa motor `appliedAtRound+amount` kuralına düşer (eski kayıtlar çalışır). |
| R3 | olay | `turn_started`/`turn_ended` için `payload.actorId` zorunlu; `saving_throw_resolved` ve `effect_expired` için payload kuralları | **sıkılaştırma** (yalnızca orijinalde payload anlamı tanımsız olan türlerde) | `endActorId` eşleşmesi `actorId` olmadan yapılamaz; örnek `turn_ended` olayı zaten `actorId` taşıyor (geriye uyum testi geçer). Anlam değişmez, boşluk kapanır. |
| R4 | olay | üst düzey opsiyonel `actionRunId` | toplamsal | Aynı eşya/eylem çalıştırmasından doğan olayları bağlar; farklı `eventId` ile yeniden gönderilen aynı eylemin ikinci kez uygulanmasını engeller (kabul #36). |
| R5 | savaşçı | `savingThrowBonuses` üst sınırı 15 → 20 | gevşetme | Yüksek-CR canavarlarda (ör. kadim ejderhalar) Dayanıklılık kurtarma bonusu 15'i aşabilir; eski sınır geçerli stat bloklarını reddederdi. **Kaynak kitap bu teslimatta yeniden doğrulanmadı** — Kamil gerçek katalog verisiyle teyit etmeli. |

## Şemanın ifade edemediği kurallar (motor + sunucu çekirdeği yakalar)

JSON Schema alanlar-arası kuralları ifade edemez; şu kurallar `validateCombatant` içindedir (ve sunucu çekirdeği `S7/S9`'da `current ≤ maximum` kontrolünü yapar): `hitPoints.current ≤ maximum`, `resources[].current ≤ maximum`, koşul/etki kayıt kimliklerinin benzersizliği. Bu, test #05'te açıkça gösterilir.

## Yapılmayan

* Orijinal şemanın hiçbir mevcut anlamı değiştirilmedi.
* `combatant.v1` `$id`/sürüm numarası artırılmadı (tüm değişiklikler eski belgelerle uyumlu). Kamil isterse `v1.1` etiketi verebilir.
