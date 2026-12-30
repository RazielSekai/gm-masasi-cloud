# Harita Motoru — Asset Manifest V1 ve Nesne Yerleşimi

Bu belge, Harita Motoru v1.3.0 ile gelen genel amaçlı görsel varlık sözleşmesini tanımlar. Sahne şeması geriye dönük uyumluluk için **v1** kalır. Eski sahne JSON'ları ve `type: "chest"` gibi gömülü SVG nesneleri desteklenmeye devam eder.

## 1. Asset tanımı ve sahne örneği

Asset manifesti sahne JSON'undan ayrıdır. Manifest yalnızca görsel varlığın tanımını taşır; sahneye eklenen örnek ise `assetId` ve `assetVersion` referansı ile konum/durum bilgilerini taşır. PNG/WebP/SVG dosya içeriği veya base64 veri sahne JSON'una eklenmez.

`gm_scene/asset-manifest.schema.v1.json` makine tarafından doğrulanabilen JSON Schema'dır. Manifest biçimi:

- `manifestVersion`: 1
- `assets[]`: `assetId`, `version`, `name`, `category`, `file`, `format`
- Kaynak görsel ölçüsü: `widthPx`, `heightPx`
- Oyun alanı ölçüsü: `footprintW`, `footprintH` (kare hücre biriminde)
- `anchor`: görselin pivot noktası; x/y 0–1 aralığında
- `defaultRotation`: derece
- `renderLayer`: `zemin-dekoru`, `fiziksel-nesne`, `yuzey-esyasi`, `karakter-tokeni`, `ust-katman`
- `variants[]`: aynı asset'in görsel alternatifleri
- `tags[]` ve `gameplayProperties`

Manifestte aynı `assetId` farklı sürümlerle bulunabilir; aynı `assetId@version` ikilisi birden fazla kez bulunamaz.

## 2. Dosya yolu güvenliği

`file` ve varyant `file` değerleri uygulamanın statik asset köküne göreli yollardır. Mutlak URL, protokol, data URI, ters eğik çizgi, sorgu/hash eki, boş yol parçası ve `.`/`..` dizin geçişleri reddedilir. Uzantı `format` alanıyla aynı olmalıdır. Desteklenen biçimler PNG, WebP ve SVG'dir.

Bu doğrulama dosyanın varlığını veya HTTP erişimini kanıtlamaz; gerçek dosya dağıtımı ve Storage/static path bağlantısı sonraki entegrasyon aşamasının sorumluluğundadır.

## 3. Sahne nesnesi örneği

Yeni nesne örneği:

```json
{
  "id": "e-14",
  "kind": "object",
  "assetId": "furniture.wood-table",
  "assetVersion": "1.0.0",
  "x": 18,
  "y": 12,
  "rotation": 90,
  "variant": "oak",
  "state": { "open": false },
  "name": "Meşe masa"
}
```

`x` ve `y` asset anchor/pivot koordinatıdır ve hücre birimindedir. `footprintW/H`, görselin oyun alanında kapladığı alanı belirtir; kaynak PNG/WebP/SVG piksel ölçüsüyle karıştırılmaz. Dönüş 0–360 derece aralığında normalize edilir; 90 derecenin katlarıyla sınırlı değildir.

`parentId` veya `surfaceId` bağlı eşya ilişkisini gösterir. Bağlı nesnede `x/y`, ebeveyn anchor'ına göre yerel koordinat olarak saklanır. `surfaceId` kullanılan ebeveyn asset'in `supportsItems` özelliği true olmalıdır. Ebeveyn taşındığında bağlı nesne yerel koordinatını korur ve onunla birlikte taşınır. Bağlı nesneleri olan ebeveyn silinemez; önce eşyalar ayrılmalıdır.

## 4. Oyun mekaniği semantiği

`gameplayProperties` alanındaki şu bayraklar birbirinden bağımsızdır:

- `blocksMovement`
- `blocksVision`
- `providesCover`
- `interactable`
- `walkable`
- `supportsItems`

İsteğe bağlı `collisionFootprint`, anchor'a göre yerel `x/y/w/h` dikdörtgenidir. Verilmediğinde, `blocksMovement=true` nesnelerinin tam görsel footprint'i çarpışma alanı olarak kullanılır.

v1.3.0 yerleşim doğrulaması harita sınırını, asset varlığını/sürümünü, destek yüzeyini ve `blocksMovement` işaretli nesneler arasındaki döndürülmüş dikdörtgen çakışmasını denetler. Görsel footprint'in harita/supported-surface sınırını aşması da reddedilir. Fiziksel çarpışma kontrolü, çarpışma alanı olan nesneleri engeller. Dekoratif ve hareket engeli olmayan nesnelerin manuel olarak üst üste çizilmesine izin verilir; `auditScenePlacements(scene, manifest)` bunların görsel footprint çakışmalarını uyarı olarak raporlar. Zemin dekoru ve üst katman bezemeleri kasıtlı katmanlama olarak değerlendirilir. `findFreePlacement(scene, entity, manifest, options)` deterministik, yakın-komşu aramasıyla görsel çakışmasız aday konum döndürür; mevcut sahneye kendiliğinden nesne eklemez. Zemin araması grid haritalarda `#` duvar ve `,` koridor hücrelerini, geometri içindeki yol/tünel/kanal/geçit/servis güzergâhlarını, yürüyüş alanlarını, kapı ve giriş açıklıklarını korur. `placementType` zemin dışındaysa otomatik arama güvenli biçimde aday üretmez. Manuel sahne denetimi `wall`/`wall_mount` için `geometry.walls` çizgilerine (varsa kapı boşluklarını koruyan açık segment listesi) veya yalnızca segment verisi yoksa `geometry.wall` dikdörtgeninin kenarlarına temas aranmasını; `deck` için görsel footprint'in `geometry.deck` dikdörtgeni içinde kalmasını doğrular. `water` türünde tekne/yüzen nesnenin tüm görsel footprint'i `geometry.water` dikdörtgeninin içinde kalmalıdır; bu yüzey liman üreticisinde sağlanır. `roof` ve `ceiling` türleri için yüzey sözleşmesi henüz bulunmadığından bunlar `unsupported-placement-type` uyarısıyla işaretlenir. Duvar, güverte ve su türleri otomatik yerleşim adayı üretmez; GM konumu elle belirler ve denetimden geçirir. Görsel footprint uyarıları otomatik olarak sahne kaydını engellemez; GM/otomatik yerleştirici raporu değerlendirmelidir. `placementType` henüz her mekân ailesinin duvar/su/çatı geometrisine karşı koordinat düzeyinde doğrulanmaz. Görüş hattı/cover hesaplaması, hücre bazlı yol bulma ve karakter tokenı hareket engeli kontrolü bu ilk dilimde uygulanmış değildir; bayraklar daha sonraki mekanik tüketiciler için manifestte korunur.

## 5. Render katmanları

Çizim sırası düşükten yükseğe:
1. zemin dekoru
2. fiziksel nesne
3. yüzey eşyası
4. karakter tokenı
5. üst katman

Aynı katmanda nesneler Y koordinatına ve ardından sabit kimliğe göre sıralanır. Asset görseli SVG `image href` ile göreli dosya yolundan çizilir; dosyanın içeriği sahneye gömülmez.

## 6. API

- `validateAssetManifest(manifest)`: manifesti doğrular ve normalize eder.
- `resolveAsset(manifest, assetId, version)`: tam kimlik/sürüm eşleşmesini çözer.
- `addEntity(scene, entity, manifest)`: asset tabanlı nesne ekler ve yerleşimi denetler.
- `moveEntity(scene, id, position, manifest)`: nesneyi taşır/döndürür; başarısız yerleşimde eski koordinatları geri yükler.
- `setEntityVariant(scene, id, variant, manifest)`: nesnenin görsel varyantını değiştirir.
- `updateEntityState(scene, id, patch)` / `setEntityState(scene, id, state)`: durum alanlarını birleştirir veya bütünüyle değiştirir; JSON'a yazılır.
- `attachEntity(scene, childId, parentId, {x,y}, manifest)`: eşyayı destek yüzeyine yerel koordinatla bağlar.
- `detachEntity(scene, id, manifest)`: eşyayı dünya koordinatına ayırır.
- `getEntityWorldPose(scene, id)`: bağlı nesnenin dünya koordinat/dönüşünü verir.
- `deserializeScene(json, {assets: manifest})`: asset referanslı kayıtları manifestle doğrulayarak açar.
- `renderToString(scene, {assets: manifest})`: PNG/WebP/SVG asset referanslarını sahne SVG'sine çizer.

Manifest verilmeyen eski v1 sahneler ve eski `type` tabanlı gömülü nesneler önceki davranışla yüklenir. Asset referansı içeren sahne, referansları doğrulamak ve çizmek için aynı manifest sürümünü gerektirir.

## 7. Supabase kayıt sözleşmesi

`20261229140000_s02_scene_asset_manifest_v1.sql` migration'ı `gm_scene.asset_catalog` tablosunu oluşturur. Manifest yayımlama RPC'si yalnızca `service_role` claim'i ile çalışır; uygulama/oda üyeleri tabloya doğrudan erişemez. `s02_scene_asset_manifest_read_v1` geçerli oda davetiyle birlikte ya oda üyeliğini ya da GM anahtarını doğruladıktan sonra yayımlanmış asset kayıtlarını döndürür; GM erişimi oyuncu üyeliği gerektirmez.

`s02_scene_save_v1` artık 11 sahne ailesinin tamamını kabul eder. Asset örneklerinde tam `assetId + assetVersion` eşleşmesini ve varsa varyantı katalogla karşılaştırır; dosya yolu veya görsel verisini sahneye gömülü olarak kabul etmez. `parentId`/ `surfaceId` bağlarını ve destek yüzeyi `supportsItems` bayrağını da doğrular. Mevcut kimlik doğrulama, GM anahtarı, revizyon kontrolü, idempotency makbuzları, 4 MB belge sınırı ve 500 varlık sınırı korunur.

PostgreSQL kaydı asset referansının gerçek katalog karşılığını ve yüzey semantiğini doğrular. Döndürülmüş poligon çakışması ve harita sınırı denetimi şu an istemci Harita Motoru'nda uygulanır; bu ilk dilimde sunucuda hücre bazlı hareket/yol bulma veya görüş hattı hesaplaması yapılmaz.

Standalone GM arayüzü manifesti RPC'den yükler. Manifest boşsa yerleşik 10 çizim türü kullanılabilir; görsel metadata ve dosyalar yayımlandığında kategori/arama seçicisi RPC yanıtıyla dolar.

Kaynak vektör dosyası mevcutsa manifestte isteğe bağlı `sourceFile` alanıyla tutulur; `file` oyun içi render dosyasıdır, `sourceFile` ise düzenlenebilir SVG kaynağıdır.
