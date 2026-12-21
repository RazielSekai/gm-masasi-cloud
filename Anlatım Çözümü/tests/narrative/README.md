# GM Masası — Anlatı Denetim Test Düzeneği V1

Bu klasör, GM Masası'nın mevcut anlatı aktarım akışındaki doğrulanabilir davranışları ve bilinen riskleri tekrarlanabilir şekilde denetler. Uygulamayı veya veritabanını değiştirmez.

## Gereksinim

Node.js 18 veya üzeri. Harici npm paketi gerekmez; node:test, assert, vm ve diğer tüm bağımlılıklar Node.js'in yerleşik modülleridir.

## Çalıştırma

Testler varsayılan olarak Anlatım Çözümü/A16_33_6_Anlati_Yonetmeni_PROTOTIP.html dosyasını kaynak alır:

```sh
node --test "Anlatım Çözümü/tests/narrative/audit.cjs"
```

Başka bir HTML sürümü için:

```sh
GM_NARRATIVE_HTML="/mutlak/yol/GM_Masasi_A16_33_5_GUVENLI_ANLATI_YENIDEN_TABANLAMA.html" node --test "Anlatım Çözümü/tests/narrative/audit.cjs"
```

SQL migration yerel olarak mevcutsa, canlı veritabanına bağlanmadan statik kontrolleri de aç:

```sh
GM_NARRATIVE_SQL="/mutlak/yol/A16_32_ANLATI_MOTORU_MIGRATION.sql" node --test "Anlatım Çözümü/tests/narrative/audit.cjs"
```

## Yeni saf sahne bağlamı denetimi

Sahne Yönetimi Sözleşmesi için yan etkisiz çözümleyici ve sözleşme testleri:

```sh
node --test "Anlatım Çözümü/tests/narrative/scene-context.test.cjs"
```

- `scene-context.cjs`: Yalnızca verilen yapılandırılmış girdiyi okur; veritabanına, ağa veya uygulama durumuna yazmaz.
- `scene-context.test.cjs`: Sahne kimliği, NPC mevcudiyeti, bilgi edinme kanıtı, oyuncu eylemleri ve katılımcı önceliğini denetler.
- Bu modül henüz A16.33.6 oyun akışına bağlanmamıştır. Testlerin geçmesi entegrasyonun veya canlı dağıtımın tamamlandığı anlamına gelmez.

## Test sınıfları

- Normal testler: Mevcut kaynakta doğru çalışması beklenen davranışları doğrular.
- REPRO testleri: Bilinen kusurları/riski bilerek yeniden üretir. Bunların yeşil olması kusurun düzeldiği anlamına gelmez; test adı ve çıktı bunu açıkça belirtir.
- skip: Bu depo kopyasında bulunmayan SQL gibi harici bir kaynak sağlanmadığında testin atlandığını gösterir.

## Sınırlar

- HTML'den belirli fonksiyon bölümleri doğrudan alınır ve kontrollü bir vm ortamında çalıştırılır. Test adaptörleri yalnızca kaynak fonksiyonların ihtiyaç duyduğu dar bağımlılıkları sağlar; gerçek tarayıcı veya Supabase davranışını taklit ettikleri iddia edilmez.
- Paketleyici ve uygulama akışı için bazı kontroller gerçek HTML kaynak metni üzerinde statik incelemedir.
- SQL testleri yalnızca verilen migration dosyasını metinsel olarak inceler. PostgreSQL işlemi, kilitlenme veya eşzamanlılık testi değildir.
- Hiçbir test canlı Supabase'e bağlanmaz, RPC çağırmaz veya veri yazmaz.
- Anlatı kalitesi, gerçek model çıktıları ve kör A/B değerlendirmesi bu düzeneğin kapsamı dışındadır.

## İlk bulguların yorumu

REPRO olarak işaretli testler mevcut tasarımın bilinen sınırlılıklarını görünür kılar. Başlangıçta amaç hepsini yeşil yapmak değil; davranışları sabitlemek ve sonraki düzeltmelerde regresyon oluşmasını engellemektir. Bir kusur giderildiğinde ilgili REPRO testi güvenli davranışı doğrulayan normal bir teste dönüştürülmelidir.