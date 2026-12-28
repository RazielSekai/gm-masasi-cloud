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

### Nesne yayınlama şartları

Bu adapter yalnızca okur. İlerideki import/publish servisi dosyayı aynı sabit yola yüklerken:
- `application/json` içerik türünü kullanmalı.
- Aynı paket kimliği+sürümü için mevcut nesnenin üzerine yazmamalı.
- Önce tam runtime paket doğrulamasını, sonra SHA-256'yı hesaplamalı.
- Manifestoya yazılan digest'i tam olarak yüklenen UTF-8 JSON baytlarının digest'i olarak kaydetmeli.
- Yeni içerik için yeni sürüm ve yeni manifest yayınlamalı.

### Henüz yapılmamış olanlar

Bucket'ın projede oluşturulması/özelliklerinin doğrulanması, private upload/publish adapter'ı, immutable kampanya manifestosu kayıt deposu, oda-kampanya atama RPC'si ve Orchestrator bağlantısı bu teslimatın dışında. Bu adapter gerçek bir depoda smoke-test edilmedi; yalnızca sahte HTTP yanıtlarıyla test edilir. Canlı projede bucket veya nesne oluşturulmadı.
