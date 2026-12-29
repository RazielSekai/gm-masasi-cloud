## GM Masası — Güvenilir Kampanya Paket Yükleyicisi V1

### Amaç

Yükleyici, yetkili kampanya kaydından alınan manifestoya göre dünya, macera modülü ve referans paketlerinin tam sürümlerini güvenilir sunucu deposundan yükler. Paket baytları parse edilmeden önce SHA-256 hesaplanır ve manifestodaki digest ile birebir karşılaştırılır.

### Güven sınırı

`loadAdventureCampaignPackagesV1` ağ veya veritabanı bağlantısı kurmaz. `fetchPackageBytes` bağımlılığını sunucu tarafında oluşturulan adapter sağlar. Bu adapter özel Storage veya yalnızca sunucunun erişebildiği kayıt sistemini kullanmalıdır; hiçbir zaman tarayıcı/oyuncu/model girdisini kaynak URL, paket kimliği, sürüm veya dosya yolu olarak kabul etmemelidir.

Manifestonun kendisi de yetkili ve değiştirilemez kampanya kaydından gelmelidir. Kullanıcıdan veya modelden doğrudan alınmış manifesto bu fonksiyona verilmemelidir.

### Yükleme sırası

1. Kampanya manifestosu saf şema doğrulamasından geçer.
2. Dünya, macera modülleri ve dünya/kampanya referans paketleri exact kimlik, sürüm ve digest pin'lerinden toplanır. Çakışan aynı referans paketi kimliği/sürümü kapalı hata verir.
3. Her paket yalnızca güvenilir byte-source adapter'ından istenir.
4. Ham bayt boyutu 1–256.000 aralığında kontrol edilir.
5. SHA-256 ham baytlar üzerinden hesaplanır. Digest eşleşmeden JSON parse edilmez.
6. UTF-8 decode ve JSON parse yapılır; ilgili paket türünün strict V1 validator'ı çağrılır.
7. Paket içindeki kimlik ve sürüm, manifestodaki pin ile eşleşmelidir.
8. Bütün macera düğümlerindeki NPC, konum, bölge, fraksiyon, ipucu, sır, lore ve eşya referansları yüklenen dünya/kampanya referans paketlerinde çözülür. Eksik, yinelenen veya tür uyuşmazlığı kampanya yüklemesini reddeder.

Yükleme tamamen başarılı olmadıkça kısmi kampanya döndürülmez. Fonksiyon yalnızca doğrulanmış payload'ları döndürür; canlı oda state'i değiştirmez.

### Çıktının kullanımı

Sunucu, dönen dünya, modül ve referans paketlerinden aktif oda imlecinin gösterdiği modül/düğümü seçerek `buildAdventureGmContextV1` çağrısına girdi hazırlayabilir. GM bağlamı oyuncuya doğrudan verilmemelidir; oyuncu görünümü ayrıca referans paketinin görünürlük projeksiyonundan oluşturulmalıdır.

### V1 sınırı

Bu teslimat ham byte doğrulama, şema kontrolü ve çapraz referans çözümlemesini sağlar. Henüz özel Storage/Postgres byte-source adapter'ı, immutable campaign manifest registry, room-to-campaign assignment, cursor read, Orchestrator çağrısı veya cache/TTL politikası yoktur. Yükleyicinin gerçek veri deposundan çağrılması ve güven sınırlarının korunması ayrı sunucu entegrasyon işidir.
