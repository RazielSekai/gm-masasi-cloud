# GM Masası Macera Paketi — Sözleşme V1

Bu klasör, sürümlü macera paketlerinin içerik sınırıdır. İlk artırım yalnızca statik paket doğrulamasını içerir.

## Kapsam

- Protokol, şema sürümü, paket kimliği ve semver sürümü doğrulanır.
- Bölümler ve düğümler kararlı kimliklerle tanımlanır.
- Başlangıç düğümünün pakette bulunması zorunludur.
- NPC, ipucu ve sır referansları ayrı kimlik önekleri kullanır.
- Geçiş hedefleri aynı paket içindeki düğümlere bağlanır.
- Bilinmeyen alanlar, yinelenen kimlikler, bozuk referanslar, kopuk geçişler ve aşırı büyük paketler reddedilir.

## Bilinçli olarak kapsam dışı

- Aktif oda/kampanya ilerleme durumu ve olay defteri yoktur.
- Kanıt çözümleyici, geçiş kabulü veya dal ilerletme yoktur.
- Gemini / Macera Gözcüsü çağrısı yoktur.
- GM Orchestrator veya GM Context bağlantısı yoktur.
- Supabase tablo, RPC veya migration yoktur.
- Mevcut oyun mekanikleri, hafıza, NPC, görev, envanter, savaş veya sahne motorlarında değişiklik yoktur.
- Canlı veritabanına erişim veya deployment yoktur.

entry_conditions ve completion_conditions bu sürümde yalnızca açıklayıcı metin dizileridir. Çalıştırılabilir koşul değildir ve runtime tarafından yetkili karar olarak kullanılamaz. Otomatik geçişten önce kanıta bağlı, türlenmiş koşul operatörleri tanımlanmalıdır.

## Test

node --experimental-strip-types --test supabase/functions/_shared/adventure-package.v1.test.mjs

Doğrulayıcı paket nesnesini değiştirmez. Başarılı sonuç orijinal nesneyi; başarısız sonuç sabit issue kodları ve JSON yollarını döndürür.
