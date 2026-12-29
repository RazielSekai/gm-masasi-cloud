# Macera paketi yayınlama kontrol listesi

Bu liste, kaynak dosyasından ilk oda atamasına giden kontrollü yayın sürecini tanımlar. Yükleyici ve veritabanı kayıt katmanı henüz Orchestrator'a bağlanmadığından, bu adımların tamamlanması tek başına canlı oda ataması yapmaz.

## Yeni sürüm hazırlığı

- [ ] Yeni içerik için mevcut yayımlanmış dosyanın üzerine yazmak yerine yeni SemVer sürümü belirle.
- [ ] JSON dosyasını `adventures/packages/<package-id>/<version>.json` yoluna ekle.
- [ ] Paket içindeki `package_id` ve `package_version` değerlerinin klasör/dosya yolu ile birebir eşleştiğini doğrula.
- [ ] Yeni katalog girdisini önce `draft` durumuyla `adventures/catalog.v1.json` dosyasına ekle.
- [ ] Başlangıç düğümünü, tüm bölüm/düğüm/geçiş kimliklerini, referansları ve paket içi geçiş hedeflerini kontrol et.
- [ ] Çalıştırılabilir geçiş koşullarını serbest metin yerine desteklenen `completion_policy` ile tanımla. `entry_conditions` ve `completion_conditions` açıklayıcı metinlerdir.
- [ ] NPC, ipucu ve sır referanslarının gerçek içerik kaynaklarında tanımlı olduğunu ayrıca gözden geçir. Paket doğrulayıcısı yalnızca kimlik biçimini doğrular; dış kaynağın varlığını kanıtlamaz.
- [ ] Macera paket testlerini ve Deno tür kontrollerini CI'da geçir.

## Yayına alma

- [ ] İçerik ve mekanik incelemesi tamamlandıktan sonra katalog girdisini `published` yap.
- [ ] Paket JSON'u ve katalog değişikliğini aynı Git commit'inde tut.
- [ ] Kaynak yükleyicisinin yapılandırmasına dal adı veya etiket değil, tam 40 karakterlik commit SHA ver.
- [ ] Sunucu çağrısında tam `package_id + package_version` belirt; `latest`, varsayılan veya model seçimi kullanma.
- [ ] Oda ataması öncesinde güvenilir sunucu bağlamının doğru oda ve kampanya için bu paketi seçtiğini doğrula.
- [ ] İlk kayıt için doğrulanmış paketi sunucu tarafında `registerPackage` akışına ver; tarayıcıdan veya model çıktısından paket içeriği kabul etme.

## Sürüm emekliliği ve mevcut odalar

- [ ] Yeni oda atamalarını kapatmak için eski katalog girdisini `retired` yap; kaynak dosyasını silme veya aynı sürüm numarasını yeniden kullanma.
- [ ] Mevcut oda cursor'ları tam paket kimliği/sürümüne bağlıdır; katalog durumundaki değişiklik mevcut oda kaydındaki immutable paket kopyasını değiştirmez.
- [ ] Orchestrator, oda oluşturma/atama ve veritabanı kayıt entegrasyonu tamamlanmadan bu kaynağı canlı oyun akışında kullanılmış sayma.

## Güvenlik sınırı

Katalog bir allow-list'tir; kimseye oda atama yetkisi vermez. Kaynak yükleyicisi yalnızca JSON okur ve doğrular. Veritabanına kayıt, oda ataması, canlı migration ve deployment ayrı yetkili işlemlerdir.
