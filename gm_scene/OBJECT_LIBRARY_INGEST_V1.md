# GM Masası — Nesne Kütüphanesi Aktarım Hattı V1

Bu paket, obje/görsel üretiminden bağımsızdır. Kaynak kütüphane hazır olduğunda PNG/SVG dosyalarını Storage'a, sürümlü metadata'yı gm_scene.asset_catalog tablosuna aktarır. Kaynak ZIP'i değiştirmez; normal çalıştırmada hiçbir uzak sisteme yazmaz.

## Ön koşullar

- Python 3.10+ (yalnızca standart kütüphane kullanılır).
- Supabase projesinde gm-scene-assets public bucket'ı ve s02_scene_asset_manifest_publish_v1 RPC'si bulunmalıdır.
- Yayınlama için yalnızca yayınlayan kişinin makinesinde tanımlı SUPABASE_URL ve SUPABASE_SERVICE_ROLE_KEY ortam değişkenleri gerekir. Bu değişken hem yeni opaque `sb_secret_...` sunucu anahtarını hem de eski JWT tabanlı `service_role` anahtarını kabul eder. Yeni `sb_secret` anahtarı yalnızca `apikey` başlığında gönderilir; JWT olmadığı için `Authorization: Bearer` başlığına konmaz. Eski `service_role` JWT'si ise `apikey` ve `Authorization: Bearer` başlıklarında birlikte gönderilir. `sb_publishable` hiçbir zaman yayınlama için kabul edilmez. Anahtar dosyaya, manifest'e veya komut satırı argümanına yazılmaz.

## Kuru doğrulama

Depo kökünden:

~~~bash
python gm_scene/tools/import_object_library.py \
  --zip /path/to/object-library.zip \
  --out build/gm-scene-object-assets
~~~

Komut:
1. ZIP içinde tek bir MASTER_MANIFEST.json arar.
2. Master manifest ile her paket manifestinin sayılarını, kimliklerini ve sürümlerini karşılaştırır.
3. PNG ve özgün SVG dosyalarının SHA-256 değerlerini doğrular.
4. Dosya yollarını ve dosya boyutlarını kontrol eder.
5. Kaynak metadata'yı motor manifestine dönüştürür ve özgün kaydı sourceMetadata altında saklar.
6. Normalize manifesti, dosya ağacını ve import-report.json raporunu üretir.

Kuru çalışma Supabase Storage'a dosya yüklemez ve katalog RPC'sini çağırmaz.

## Yayınlama

Önce aynı komutu --publish olmadan çalıştırıp raporu inceleyin. Kütüphane onaylandıktan ve yeni bir sürümün yayımlanması istendiğinde:

~~~bash
export SUPABASE_URL="https://<project-ref>.supabase.co"
export SUPABASE_SERVICE_ROLE_KEY="<service-role-key>"

python gm_scene/tools/import_object_library.py \
  --zip /path/to/object-library.zip \
  --out build/gm-scene-object-assets \
  --publish
~~~

Yayınlama önce bucket'ın varlığını, public durumunu ve dosya boyutu sınırını doğrular. Dosyaları asset kimliği ve sürümüne göre değişmez yollara yükler; sonra service-role-only manifest RPC'sini çağırır. Var olan dosyanın SHA-256'sı aynıysa yeniden kullanılır; aynı yolda farklı içerik varsa üzerine yazılmaz ve işlem durur. Aynı assetId@version için farklı metadata da veritabanı tarafından reddedilir. Değişen bir obje için yeni version kullanılmalıdır.

## Kaynak → motor eşlemesi

- anchor: "center" → {x: 0.5, y: 0.5}.
- object, wall ve foliage → fiziksel-nesne; light → ust-katman; floorDecor → zemin-dekoru.
- placementType, allowedRotations, görsel footprint ve durum seçenekleri motorun desteklediği alanlara aktarılır.
- v3.1 kütüphanesinin eksik placementType alanları artık açık bir uyumluluk profiliyle tamamlanır: `gm.ship.*` varsayılanı `deck`; `gm.manor.*`, `gm.tundra.*`, `gm.ruins.*`, `gm.undercroft.*`, `gm.cult_sanctum.*` ve `gm.desert.*` varsayılanı `floor` olur. Görsel olarak doğrulanmış 22 özel varlık override ile `wall`, `wall_mount` veya `ceiling` olarak eşlenir. Örnekler: gemi lumbozları duvar, gemi fener askısı duvar askısı, malikâne duvar halısı duvar, avize tavan, hücre kapıları duvar, manacles/duvar meşaleleri duvar askısı. Bu eşlemeler `normalizations[]` raporunda varlık kimliğiyle yazılır.
- Bilinen v3.1 ailelerinden olmayan ve placementType alanı bulunmayan eski bir varlığa sessizce aile tahmini yapılmaz: `floor` geriye uyumluluk varsayımı kullanılır ve `unprofiled-legacy-placement-defaulted-floor` uyarısı üretilir. Böyle bir obje katalog yayını öncesinde manuel QA gerektirir.
- visualFootprintW/H yoksa görsel footprint, mevcut renderer'ın zaten kullandığı fiziksel `footprintW/H` değerlerine eşit olarak yazılır. Bu dönüşüm çizim boyutunu değiştirmez; `normalizations[]` içinde `visual-footprint-equals-physical-footprint` olarak kaydedilir. Sonradan gerçek görsel taşma tespit edilen varlıklarda açık visualFootprintW/H ayrıca tanımlanmalıdır.
- PNG görsel denetimi, desteklenen 8-bit RGBA ve interlace'siz görsellerde alfa maskesinin gerçek sınır kutusunu, alfa görünür piksel oranını (`visiblePixelCoveragePct`), alfa sınır kutusunun canvas alanına oranını (`alphaBoundsAreaPct`) ve merkez kaymasını ölçer. Merkez kayması 32 pikseli, alfa görünür piksel oranı %5'in altını aşan veya kaynak `qaMetrics` değerleri PNG'nin güncel alfa ölçümleriyle uyuşmayan varlıklar `visualDiagnostics.candidates[]` içine alınır. Kaynak QA karşılaştırmasında kutu/ölçü farkı 0,51 piksel, yüzde farkı 0,05 puan toleransla değerlendirilir. Bu yalnızca inceleme işaretidir; pivot, footprint, dosya veya manifest metadata'sı otomatik değiştirilmez. Desteklenmeyen PNG kodlamaları yapısal olarak doğrulanır, ancak alfa geometrisi raporlanmaz.
- `import-report.json` şu ayrı kayıtları üretir: `normalizations[]` kayıpsız varsayım/eşlemeleri; `warnings[]` manuel dikkat gerektiren aktarım sorunlarını; `visualDiagnostics` ise alfa geometrisi ölçümlerinden türetilen görsel inceleme adaylarını açıklar. `sourceQaComparedCount` ve `sourceQaMismatchCount`, eski kaynak QA kayıtlarıyla ölçülen PNG arasındaki farkları sayar. Görsel inceleme adayları aktarımı tek başına başarısız kılmaz. Bilinen v3.1 profilinde 470 placement ve 898 visual-footprint normalizasyonu ayrı ayrı izlenebilir.
- variants: ["default"] bir görsel alternatifi olmadığı için boş image-variant listesine çevrilir. Kapı/sandık gibi gerçek seçenekler stateOptions olarak saklanır.
- Metinsel providesCover (half, full vb.) motorun boolean alanı ve coverLevel alanına çevrilir.
- Eski paketlerdeki `format: "png+svg"` değeri PNG render formatına normalize edilir; `source` alanı SVG `sourceFile` eşdeğeri, `sha256.png/svg` alanları da güncel SHA-256 alanlarının eşdeğeri olarak okunur. Özgün alanlar sourceMetadata içinde korunur.
- Eski `renderLayer` değerleri `environment`/`ground_object` → fiziksel nesne, `ground_detail` → zemin dekoru, `creature` → karakter tokenı olarak eşlenir. `placementType: "ground"` → `floor` olarak normalize edilir.
- `center`, `bottom-center` ve `top-center` pivot adları sırasıyla (0.5, 0.5), (0.5, 1.0) ve (0.5, 0.0) anchor koordinatlarına çevrilir.
- Özgün SVG içindeki yalnızca `data:image/png;base64` gömülü PNG referansları kabul edilir; veri PNG/CRC/IDAT kontrollerinden geçmeli ve her gömülü kopyanın SHA-256 değeri ana PNG ile aynı olmalıdır. Tekrar eden aynı görsel referansları kabul edilir. Dış URL, script, olay işleyicisi, DTD/entity ve dış CSS kaynakları yasaktır. Bu SVG sarmalayıcıları kayıpsız saklanır ve aktarım raporunda düzenlenebilir vektör olmadıklarına dair uyarı üretilir.
- Kaynağın özgün asset nesnesi; QA ölçüleri, özel etkileşim alanları ve motorda henüz mekanik karşılığı olmayan diğer metadata dâhil sourceMetadata.sourceAsset altında kayıpsız tutulur. Bunlar otomatik olarak oyun kuralı çalıştırmaz.
- Özgün SVG ayrıca sourceFile olarak saklanır; sahnede çizilen görsel PNG/WebP dosyasıdır.

## Sınırlar ve güvenlik

- Bir manifest en çok 5.000 asset, bir asset dosyası en çok 6 MiB, kaynak metadata en çok 32 KiB'dir.
- Kaynak ZIP en çok 128 MiB sıkıştırılmış ve 512 MiB açılmış veri içerebilir; ZIP girdisi sayısı 50.000 ve tek girdinin sıkıştırma oranı 200:1 ile sınırlıdır.
- Her obje için ana görsel ve özgün SVG kaynak dosyası zorunludur. PNG/WebP gerçek dosya başlığı ve piksel ölçüleri metadata ile eşleştirilir; PNG chunk CRC ve IDAT akışı doğrulanır. PNG raster açılımı en çok 16.777.216 piksel ve 128 MiB bütçeyle sınırlıdır. WebP'de gerçek VP8/VP8L görüntü chunk'ı zorunludur. SVG XML olarak ayrıştırılır; script, olay işleyicileri (`onload` vb.), foreignObject, DTD/entity ve dış kaynak referansları reddedilir.
- Raster görsellerde alfa kanalı bulunmaması aktarımı engellemez; rapora uyarı eklenir ve yayımdan önce görsel QA gerektirir.
- Varyant dosyaları da gerçek biçim ve ölçü kontrollerinden geçer; dosya hash'leri staging raporuna hesaplanarak yazılır. Kaynak manifestte hash verilmişse hash eşleşmesi zorunludur.
- Dosya yollarında mutlak yol, protokol, ters eğik çizgi ve .. dizin geçişleri kabul edilmez.
- Katalog doğrudan istemci yazmasına kapalıdır. Yayınlama service-role kontrolüyle yapılır; oda üyeleri doğrulanmış manifesti okur.
- Sahne JSON'u resim veya base64 içermez; yalnızca asset kimliği ve sürüm referansı içerir.
- Bu araç obje çizmez, adlandırmaz veya kaynak dosyaları değiştirmez. Obje üretimi tamamlanıp onaylandığında aktarım işini yapar.

## Kabul testleri

~~~bash
python -m unittest discover -s gm_scene/tools -p "test_*.py" -v
node gm_scene/gm_scene_object_assets.test.js
~~~
