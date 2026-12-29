# GM Masası — Açık Kaynak Harita Üreticileri İncelemesi

**Tarih:** 29 Aralık 2026  
**Karar:** Tek bir jeneratörle her şeyi çözmeye çalışma. Harita Motoru, birden fazla üreticiyi ortak veri sözleşmesine bağlayan oyun-otoriteli bir katman olarak kalsın.

## Kısa karar

| Sağlayıcı | Güçlü olduğu iş | Lisans | Önerilen rol |
|---|---|---|---|
| Town Forge 1.3.1 / Engine 2 | Köy, kasaba, şehir, mahalle, yollar, arazi ve önemli yapılar | MIT | Yerleşim ve bölgesel çevre üretimi — ilk prototip eklendi |
| Azgaar Fantasy Map Generator 1.164.0 | Kıtalar, dünya, bölgeler, nehirler, yollar, siyasi/yerleşim katmanları, GeoJSON/JSON dışa aktarımı | MIT | Dünya ve geniş bölge haritası — sonraki sağlayıcı |
| GDxU / @halftheopposite/dungeon 0.2.3 | BSP ile oda/koridor yerleşimi, el yapımı oda şablonları, tile/props/monsters katmanları | MIT | Zindan ve taktik iç mekân üretimi — sonraki sağlayıcı |

Kaynaklar:
- Town Forge: https://github.com/Obsidian-TTRPG-Community/Town-Forge
- Azgaar: https://github.com/Azgaar/Fantasy-Map-Generator
- GDxU: https://github.com/GDxU/dungeon
- GDxU npm paketi: https://www.npmjs.com/package/@halftheopposite/dungeon

## 1. Town Forge — yerleşimler

Town Forge MIT lisanslıdır. Engine 2, seed, terrain, settlement size ve extent ile deterministik yerleşim üretir. Arazi türleri inland, river, coastal, lake ve mountain; boyutlar hamlet, village, small town, town, large town, small city, city, large city ve metropolis. Surlar, kale, katedral/tapınak, pazar, kışla, kule, liman, değirmen ve ahır gibi landmark'lar desteklenir.

Bu PR'daki entegrasyon:
- Sadece saf üretim çekirdeğini vendore eder.
- Obsidian plugin UI'si, not dosyaları, kullanıcı tarafından izin verilen pin script'leri ve diğer companion plugin kodunu almaz.
- Tam Town Forge Scene verisini kayıpsız saklar.
- Yol, su, ev, orman, çiftlik, sur, yapı, landmark ve benzeri öğeleri ayrı GeoJSON-benzeri feature kayıtlarına dönüştürür.
- V1 GMSceneEngine ve canlı A16.35.1 ekranına dokunmaz.

Sınırlar:
- Bir yerleşimin dış görünüşünü üretir; evlerin iç planını, zindan odalarını veya taktik karşılaşma haritasını üretmez.
- Koordinatları kendi yerel harita birimleridir; doğrudan 5 ft D&D hücresi değildir.
- Üretilmiş yol/duvar/ev alanları otomatik olarak GM Masası'nın geçilebilirlik, görüş hattı veya hareket maliyeti kuralları sayılmaz. Bunun için ayrıca doğrulanmış oyun katmanı gerekir.

## 2. Azgaar — dünya ve bölge

Azgaar MIT lisanslı, büyük ve aktif bir açık kaynak dünya haritası üreticisidir. Hücreler, bölgeler, nehirler, yollar, işaretçiler ve zonlar için GeoJSON; tam/minimal JSON dışa aktarımı sunar. Bu, Dünya → Bölge → Yerleşim zincirini gerçek coğrafi veriyle kurmak için uygundur.

Sınırlar:
- Çıktı stratejik/harita ölçeğindedir; iç mekân veya D&D savaş hücresi üreticisi değildir.
- Kendi .map sürümleme ve geriye dönük yükleme davranışı vardır. GM Masası kayıtları bu formata bağlanmamalı; sadece normalize edilmiş dışa aktarma verisi alınmalı.
- Tam kaynak kodunu veya büyük uygulama bağımlılıklarını şimdilik ana uygulamaya kopyalamak yerine, dışa aktarma/JSON adaptörü prototipiyle başlanmalı.

## 3. GDxU Dungeon — iç mekân ve zindan

GDxU MIT lisanslıdır ve @halftheopposite/dungeon paketini yayımlar. BSP kullanarak haritayı bölgelere ayırır ve ayarlanabilir oda şablonlarını koridorlarla bağlar. Çıktı tiles, props ve monsters katmanlarını içeren yapılandırılmış bir veri nesnesidir. Oda şablonları JSON olarak yüklenip kaydedilebilir.

Sınırlar:
- Bu bir zindan/oda üreticisidir; köy veya dünya haritası üretmez.
- Tile katmanı tek başına D&D 5e 2014 hücre ölçeğini, kapı kilidi, duvar yüksekliği, görüş hattı, cover veya hareket maliyetini tanımlamaz.
- Pixel-poem sanat paketinin lisansı jeneratörün MIT lisansından ayrıdır; asset paketi ayrıca incelenmeden sanat varlıkları kopyalanmamalı.

## Önerilen ortak mimari

1. **Sağlayıcı üretimi:** Town Forge / Azgaar / GDxU kendi alanında geometri üretir.
2. **Normalize etme:** Sağlayıcı adaptörü kayıpsız kaynak sahneyi korurken ortak feature/geometri sözleşmesine dönüştürür.
3. **Harita Motoru oyun katmanı:** GM Masası kalıcı kimlikleri, parent-child ilişkilerini, girişleri, bağlantıları, kat/oda ilişkisini, grid koordinatını, 5 ft ölçeğini, engelleri, hareket maliyetini ve keşif durumunu kendi veri modelinde tutar.
4. **S-02 / Supabase:** Sadece ortak GM Masası kayıt sözleşmesini kaydeder. Sağlayıcı kütüphanesi veritabanı otoritesi olmaz.
5. **Renderer:** Sağlayıcı görseli veya GM Masası renderer'ı aynı normalize geometriyi çizebilir; çizim biçimi oyun verisi değildir.

**Kritik kural:** Bir çizginin haritada görünmesi onun kapı, geçilebilir yol veya savaş kuralı olduğu anlamına gelmez. Oyun semantiği açık, doğrulanmış özelliklerle eşleştirilir.

## Sıralı uygulama planı

1. Town Forge sağlayıcısını derle/test et, üç örnek yerleşim JSON'unu incele. (Bu PR)
2. Town Forge feature'larını ortak Harita Motoru schema v2 / hiyerarşi tasarımına bağla; eski v1 kayıtlarını koru.
3. GDxU için zindan/oda sağlayıcı adaptörü oluştur ve grid/kapı/koridor/engel semantiğini tanımla.
4. Azgaar için dünya/bölge JSON/GeoJSON adaptörü yap.
5. Üç sağlayıcıyı ortak feature ve kimlik sözleşmesinde birleştir.
6. Ancak bundan sonra canlı UI, S-02 persistence ve oyuncu/GM kabul entegrasyonuna geç.

## Birleştirme ve dağıtım sınırı

Bu prototipin derlenmesi ve otomatik testten geçmesi, canlı Harita Motoru'na bağlandığı anlamına gelmez. Canlı ekran, Supabase tabloları, RPC'ler, hareket, savaşçı bağları veya savaş kuralları bu aşamada değiştirilmeyecek. Her sağlayıcı önce kaynak geometri ve veri sözleşmesi düzeyinde test edilir.
