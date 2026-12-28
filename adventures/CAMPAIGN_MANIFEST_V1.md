## GM Masası — Kampanya Manifestosu V1

### Amaç

Kampanya manifestosu bir kampanyanın hangi dünya, macera modülleri ve referans paketleriyle oynanacağını tanımlar. Bir kampanyayı oluşturan içerikler tek JSON dosyasına gömülmez; her bileşen kendi kimliği ve sürümüyle ayrı kalır.

Manifesto değiştirilemez/sürümlü bir yayın tanımıdır. Odanın mevcut bölümü, keşifleri, görevleri, NPC hafızası veya karakter durumu manifestoda tutulmaz.

### Zorunlu yapı

- `campaign_id`, `campaign_version`, `title`: kampanyanın kimliği ve sürümü.
- `world`: tam olarak bir dünya paketinin kimlik/sürüm/digest sabitlemesi.
- `adventure_modules`: bir veya daha fazla macera modülünün tam sabitlemesi.
- `reference_packs`: sıfır veya daha fazla referans paketinin tam sabitlemesi.
- `start_adventure_id`: `adventure_modules` içindeki başlangıç modülünü seçer.

Her paket sabitlemesi `package_id`, `package_version` ve `content_sha256` alanlarını taşır. Sürüm tam SemVer olmalıdır; `latest`, dal adı veya kayan referans kabul edilmez. SHA-256 özeti, depolama adaptörünün doğrulayacağı paketin tam ham içerik baytlarına aittir. JSON'u yükledikten sonra yeniden serileştirip farklı baytların digest'ini kullanmak doğru değildir.

### Bağımlılık resolver'ı

`resolveAdventureCampaignDependenciesV1`, doğrulanmış manifestoyu güvenilir sunucu kayıt diziniyle karşılaştırır. Her bağımlılık için tür, paket kimliği, tam sürüm ve digest eşleşmesi zorunludur. Eksik kayıt, digest uyuşmazlığı, yanlış paket türü veya yinelenen registry girdisi kapalı hata verir.

Resolver yalnızca metadata eşleşmesini doğrular. Tek başına dosyanın ham bayt digest'ini hesaplamaz, paket içeriğini yüklemez veya kendi paket şemasını doğrulamaz. Güvenilir yükleyici önce exact bytes + SHA-256 kontrolünü yapmalı, ardından ilgili doğrulayıcıyı çağırmalıdır:

- Dünya paketi: world package doğrulayıcısı (henüz uygulanmadı).
- Macera modülü: `validateAdventurePackage`.
- Referans paketi: `validateAdventureReferencePackV1`.

### Güvenlik ve yayın kuralları

- Manifesto istemci veya model tarafından serbestçe seçilemez; kampanya ataması sunucu tarafında yetkilendirilmelidir.
- Paket kimlikleri, sürümleri ve digest'leri istemci girdisinden alınmamalı; yetkili kampanya kaydından okunmalıdır.
- GM'ye özel paketler genel GitHub kataloğuna veya oyuncu görünümüne konulmaz.
- Paket içerikleri ve canlı oda ilerlemesi farklı depolama katmanlarında tutulur.
- Paket güncellemesi mevcut içeriği değiştirmez. Yeni paket sürümü ve yeni manifestonun açıkça yayınlanması gerekir.

### V1 sınırı

Bu teslimat manifesto şemasını ve exact-pin metadata resolver'ını tanımlar. Henüz dünya paketi sözleşmesi, içerik depolama/indirme, ham bayt digest hesaplama, özel paket kaydı, kampanya düzenleyicisi, oda-kampanya atama RPC'si veya Orchestrator yükleme entegrasyonu yoktur. Bu nedenle manifestonun doğrulanması tek başına kampanyayı oynatılabilir yapmaz.
