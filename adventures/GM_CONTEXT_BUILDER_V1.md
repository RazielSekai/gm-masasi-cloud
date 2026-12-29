## GM Masası — Aktif Sahne Bağlam Oluşturucu V1

### Amaç

Bağlam oluşturucu, kampanya manifestosu, seçili macera modülü ve gerekli referans paketlerinden GM'nin o anki sahne için ihtiyaç duyduğu sınırlı veri görünümünü üretir. Bütün macera veya bütün dünya kaydını her model çağrısına taşımak yerine yalnızca aktif düğüm ve o düğümün açık referansları döndürülür.

### Girdi güven sınırı

Çağıran sunucu adaptörü şu işlemleri önceden yapmış olmalıdır:
1. Odayı ve aktif macera imlecini bağımsız olarak doğrulamak.
2. Kampanya manifestosunu yetkili kayıttan yüklemek.
3. Paketlerin tam ham baytları için SHA-256 hesaplamak ve manifestodaki digest ile karşılaştırmak.
4. Tam sürümü pinlenmiş paketleri yükleyip bunların payload ve digest bilgilerini bağlam oluşturucuya geçirmek.

Bağlam oluşturucu, payload şemalarını yeniden doğrular; paket kimliği/sürüm/digest eşleşmesini denetler. Ancak elindeki `content_sha256` alanından ham bayt digest'ini kendi başına hesaplamaz. Bu nedenle istemci veya model tarafından verilen digest güvenilir değildir; yalnızca güvenilir sunucu yükleyicisinin ürettiği değer kabul edilmelidir.

### Çözümleme davranışı

- Macera modülü kampanya manifestosunda tam kimlik ve sürümle bulunmalıdır.
- Referans paketleri manifestoda pinlenmiş olmalıdır; fazladan, pinlenmemiş bir paket reddedilir.
- Aktif düğüm macera modülünde tam bir kez bulunmalıdır.
- Aktif düğümün NPC, konum, bölge, fraksiyon, ipucu, sır, lore ve eşya referansları yüklenmiş, pinlenmiş referans paketlerinde çözülmelidir.
- Eksik, belirsiz, yinelenen veya türü uyuşmayan referanslar kapalı hata verir.
- Dönen bağlamda yalnızca aktif düğüm bulunur; başka düğümlerin açıklamaları ve onlara bağlı kayıtlar eklenmez.
- Referans listesine yalnızca aktif düğümün doğrudan kullandığı kayıtlar eklenir. İlgisiz referans kayıtları yüklenmiş pakette bulunsa bile bağlama taşınmaz.

### Çıktı

Çıktı yalnızca GM tarafı bağlamıdır: kampanya kimliği, dünya paketinin sabitlemesi, macera paketi kimliği, aktif bölüm/düğüm, o düğümün hedefleri ve geçiş tanımları ile doğrudan ilgili GM referans kayıtları. Kaynak Markdown veya diğer gelecek sahnelerin içeriği otomatik olarak eklenmez.

Bu çıktı oyuncuya doğrudan verilmemelidir. Oyuncu projeksiyonu, referans kayıtlarının görünürlük sözleşmesinden ayrıca üretilmeli; GM bağlamı filtrelenerek oyuncuya aktarılmamalıdır.

### V1 sınırı

Bu saf bağlam oluşturucu henüz Orchestrator'a, oda imlecine veya canlı Supabase yükleyicisine bağlanmamıştır. Dünya Paketi V1 sözleşmesi artık vardır; builder dünya özetini ve manifestodaki kimlik/sürüm/digest eşleşmesini doğrular. Dünya veya kampanya referans paketlerinden yalnızca aktif düğümün doğrudan kullandıkları bağlama eklenir. Sahneye özel harita/görsel varlıkları ve dinamik NPC bilgi güncellemeleri henüz bu bağlama dahil değildir.
