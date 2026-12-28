## GM Masası — Özel Paket Deposu Adapter'ı V1

### Amaç

`createAdventurePackageStorageByteSourceV1`, genel kampanya paket yükleyicisinin byte-source bağımlılığını Supabase Storage'a bağlar. Adapter yalnızca sunucu tarafında oluşturulmalı ve service-role anahtarı hiçbir zaman tarayıcıya, modele veya oyuncuya verilmemelidir.

### Sabit depo düzeni

- Bucket: `gm-adventure-private`.
- Bucket public olmamalı; private olmalıdır.
- Nesne yolu: `packages/{package_kind}/{package_id}/{package_version}.json`.
- Paket türleri yalnızca `world`, `adventure` ve `reference` olabilir.
- Paket kimlikleri slug, sürümler tam SemVer ile doğrulanır; istemciden URL veya dosya yolu alınmaz.
- İstekler Supabase Storage authenticated-object endpoint'ine `GET` ile yapılır.
- Ham yanıt bayt olarak döner; yükleyici ham bayt SHA-256'sını hesaplar ve ardından JSON'u parse eder.
- Yanıt `Cache-Control: no-store` ile istenir ve 256.000 baytlık nesne sınırı akış okunurken de uygulanır.

Supabase'in private bucket dosyaları public URL ile değil, authenticated endpoint veya süreli imzalı URL ile erişime açılır. Bu motor imzalı URL üretmez; dosyayı yalnızca server-side adapter ile okur. Bucket public yapılmamalı ve oyuncu/anon rollerine nesne okuma izni veren geniş bir Storage policy eklenmemelidir.

### Nesne yayınlama

`createAdventurePackagePublisherV1`, özel depoya sunucu taraflı paket yayını yapar:
- Ham UTF-8 JSON baytlarını boyut sınırı içinde alır.
- JSON parse ve ilgili world/adventure/reference strict schema validation işlemini upload öncesinde yapar.
- Aynı ham baytlar üzerinde SHA-256 hesaplar.
- Dosyayı `application/json` ile sabit yola `POST` eder.
- `x-upsert: false` kullanır; aynı paket kimliği+sürümü için mevcut nesne asla üzerine yazılmaz.
- Sonuç olarak manifestoda saklanması gereken digest'i ve tam paket kimliğini döndürür.

Yeni içerik için yeni paket sürümü ve yeni kampanya manifestosu yayınlanmalıdır. Publisher kampanya manifestosu kaydetmez veya odaya atama yapmaz.

### Henüz yapılmamış olanlar

Bucket'ın projede oluşturulması/özelliklerinin doğrulanması, immutable kampanya manifestosu kayıt deposu, oda-kampanya atama RPC'si ve Orchestrator bağlantısı hâlâ eksiktir. Okuma ve yayın adapter'ları gerçek bir depoda smoke-test edilmedi; yalnızca sahte HTTP yanıtlarıyla test edilir. Canlı projede bucket veya nesne oluşturulmadı.
