# GM Masası — Referans Paketi V1

## Amaç

Referans Paketi, macera modüllerinin kullandığı yeniden kullanılabilir dünya varlıklarını macera metninden ve oda ilerlemesinden ayırır. NPC, konum, bölge, grup, ipucu, sır, dünya bilgisi ve eşya tanımları kararlı kimliklerle sürümlü bir pakette tutulur.

Bu sözleşme herhangi bir maceraya, kampanyaya veya oyun odasına özel değildir. Bir macera modülü bu kayıtları kimlikleriyle referanslar; gerçek kayıt çözümlemesi ve sürümlü paket bağımlılıklarının doğrulanması ayrı bir manifest/loader aşamasının sorumluluğudur.

## V1 kayıt türleri

| Tür | Kimlik öneki | Örnek |
|---|---|---|
| NPC | \`npc:\` | \`npc:aldrin\` |
| Konum | \`location:\` | \`location:kulkapan-hani\` |
| Bölge | \`region:\` | \`region:north-road\` |
| Grup / fraksiyon | \`faction:\` | \`faction:ash-caravan\` |
| İpucu | \`clue:\` | \`clue:broken-wheel\` |
| Sır | \`secret:\` | \`secret:aldrin-identity\` |
| Dünya bilgisi / lore | \`lore:\` | \`lore:ancient-pact\` |
| Eşya referansı | \`item:\` | \`item:sealed-ledger\` |

Kimlikler paket genelinde benzersizdir. Paket kimliği ve sürümü SemVer biçimindedir. V1 paket başına 256.000 bayt ve en fazla 200 kayıt kabul eder.

## Ortak kayıt alanları

Her kayıt şu alanları taşır:

- \`ref_id\`: tür önekli, kararlı kimlik.
- \`kind\`: kimlik önekiyle eşleşmesi zorunlu kayıt türü.
- \`name\`: görüntüleme adı.
- \`summary\`: kısa, bağlamda kullanılabilir tanım.
- \`player_visibility\`: \`gm_only\`, \`public\` veya \`discoverable\`.
- \`tags\`: isteğe bağlı sınırlı etiket listesi.
- \`gm_notes\`: isteğe bağlı, yalnızca GM için not.

V1'de kayıtların ortak alanları bilerek sınırlı tutulmuştur. Serbest biçimli, doğrulanmayan bir \`attributes\` nesnesi kabul edilmez. Türlere özel daha zengin alanlar ihtiyaçları netleştikçe sürümlü ve doğrulamalı sözleşmeler olarak eklenmelidir.

## NPC bilgisi ve bilgi sınırları

Yalnızca NPC kayıtları isteğe bağlı \`knowledge\` listesi taşıyabilir. Her bilgi kaydı:

- \`knowledge_id\`: paket genelinde benzersiz \`knowledge:\` kimliği.
- \`content\`: NPC'nin bildiği veya bilmediği konuya ilişkin GM tarafı içerik.
- \`initial_knowledge\`: \`knows\` veya \`does_not_know\`.
- \`player_visibility\`: \`gm_only\`, \`public\` veya \`discoverable\`.

\`initial_knowledge\` GM durumudur; oyuncu projeksiyonuna asla kopyalanmaz. Bir NPC'nin bir bilgiyi bilmemesi de GM'nin bilmesi gereken bir durumdur ve oyuncuya kendiliğinden açıklanmamalıdır.

V1 bilgi kayıtları başlangıç bilgisini tanımlar. NPC'nin zaman içinde yeni bilgi öğrenmesi, unutması veya yanlış bilgi edinmesi canlı oda hafızasında ve kanıtlanmış olaylarla yönetilecek ayrı bir durum katmanıdır; değiştirilemez referans paketinin değiştirilmesi değildir.

## Görünürlük projeksiyonu

\`projectAdventureReferencePackV1\` doğrulanmış bir paketi GM veya oyuncu görünümüne dönüştürür.

### GM görünümü

GM görünümü tüm kayıtları, GM notlarını, NPC bilgi kayıtlarını ve \`initial_knowledge\` değerlerini korur. Bu çıktı sunucu tarafında tutulmalıdır.

### Oyuncu görünümü

Oyuncu görünümü izin verilen alanlardan yeniden oluşturulur; kaynak nesne kopyalanıp sonradan birkaç alanı silmek şeklinde çalışmaz.

- \`gm_only\` kayıt hiçbir koşulda oyuncuya verilmez.
- \`public\` kayıt oyuncu görünümüne eklenir.
- \`discoverable\` kayıt yalnızca \`discovered_ref_ids\` içinde sunucu tarafından doğrulanmışsa eklenir.
- NPC bilgi kayıtlarında \`gm_only\` hiçbir zaman gösterilmez.
- \`public\` bilgi görünürdür; \`discoverable\` bilgi yalnızca sunucunun doğruladığı \`discovered_knowledge_ids\` ile gösterilir.
- \`gm_notes\` ve \`initial_knowledge\` oyuncu görünümüne hiçbir zaman eklenmez.

**Güven sınırı:** \`discovered_ref_ids\` ve \`discovered_knowledge_ids\` istemciden, oyuncudan veya model önerisinden doğrudan alınamaz. Bu kimlik listeleri gelecekteki sunucu adaptörü tarafından oda kapsamındaki kanonik keşif kayıtlarından üretilmelidir. V1 projeksiyon fonksiyonu verilen listelerin güvenilirliğini kendisi kanıtlamaz.

## Macera modülüyle bağlantı

Macera düğümleri artık aşağıdaki opsiyonel referans dizilerini destekler:

- \`npc_refs\`
- \`location_refs\`
- \`region_refs\`
- \`faction_refs\`
- \`clue_refs\`
- \`secret_refs\`
- \`lore_refs\`
- \`item_refs\`

Mevcut V1 paketlerin geriye dönük uyumluluğu korunur: yeni referans dizileri yoksa sorun oluşturmaz. Doğrulayıcı önek biçimini denetler. Referansın gerçekten var olduğunu, doğru paket sürümüne bağlandığını veya görünürlük hakkını doğrulamaz; bu, kampanya manifestosu ve paket bağımlılığı resolver'ının işi olacaktır.

## Bu değişikliğin sınırları

Bu teslimat yalnızca saf TypeScript sözleşmesi, doğrulayıcı, projeksiyon ve regresyon testlerini ekler.

Henüz uygulanmamış olanlar:

1. Referans paketlerinin değiştirilemez veritabanı kaydı ve özel depolama akışı.
2. Kampanya manifestosunda world/adventure/reference paketlerinin kesin sürüm ve digest ile pinlenmesi.
3. Macera paketi referanslarının manifestoya göre çapraz çözümlemesi.
4. Keşfedilen varlık ve NPC bilgi değişimlerinin kanonik oda durumunda saklanması.
5. Oda yetkisi altında güvenilir oyuncu projeksiyonu üretilmesi.
6. Orchestrator'ın aktif sahneye gerekli referansları yüklemesi ve GM'ye doğru görünümü vermesi.

Bu nedenle bu sözleşmenin eklenmiş olması tek başına canlı macera oynatma özelliği sağlamaz. Bu, genel macera motorunun içerik/bilgi katmanındaki ilk doğrulanmış yapı taşıdır.
