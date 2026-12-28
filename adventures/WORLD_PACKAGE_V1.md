## GM Masası — Dünya Paketi V1

### Amaç

Dünya paketi, bir oyun dünyasının sürümlü kimliğini ve dünya genelinde kullanılan ortak referans paketlerini tanımlar. Birden fazla kampanya aynı dünya paketini ve aynı referans sürümlerini kullanabilir. Kampanyaya özgü modüller ve yerel referanslar kampanya manifestosunda kalır.

### Alanlar

- `package_id`, `package_version`: kararlı dünya paketi kimliği ve SemVer sürümü.
- `title`, `summary`: dünyanın GM tarafındaki temel tanımı.
- `reference_packs`: bölge, konum, fraksiyon, NPC, lore ve benzeri ortak dünya kayıtlarını içeren referans paketlerinin tam sürüm sabitlemeleri.

Her referans paketi pin'i `package_id`, `package_version`, `content_sha256` taşır. Aynı dünya içinde bir referans paketinin kimliği bir kez kullanılabilir. `latest`, branch adı veya digest'siz referans kabul edilmez.

### Bağımlılık çözümleme

`resolveAdventureWorldReferencePacksV1`, dünya paketindeki referans pin'lerini güvenilir sunucu kayıt diziniyle karşılaştırır. Tam kimlik, sürüm ve digest eşleşmesi gerekir. Eksik kayıt, digest uyuşmazlığı veya yinelenen kayıt kapalı hata verir.

Dünya paketi kendi başına referans kayıtlarını içermez; bunları ayrı ve yeniden kullanılabilir Referans Paketleri V1'e bağlar. Bu ayrım dünya kanonunu tek, büyüyen JSON belgesine dönüştürmeden sürümlemeyi sağlar.

### Kampanya ile ilişki

Kampanya manifestosu dünya paketinin kendisini exact SemVer ve SHA-256 ile pinler. Kampanya ayrıca macera modüllerini ve kampanyaya özel ek referans paketlerini pinleyebilir. Dünya ve kampanya aynı referans paketini kullanıyorsa kimlik, sürüm ve digest tamamen aynı olmalıdır; farklı sürüm için yeni dünya/kampanya manifestosu yayımlanır.

### V1 sınırı

Bu teslimat dünya paketi şemasını ve referans metadata resolver'ını sağlar. Ham bayt digest hesaplaması, paketlerin özel depolamadan alınması, DB kayıtları, dünya/kampanya paketlerinin birleştirilmiş tam bağımlılık grafiği ve oda yetkisi altında Orchestrator'a yükleme henüz uygulanmamıştır. Dünya özeti GM bağlamına eklenebilir; oyuncu görünürlüğü için otomatik bir dünya özeti projeksiyonu tanımlı değildir.
