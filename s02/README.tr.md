# S-02 · A16.35.0 geçişi

Bu dal canlı Supabase'e uygulanmadı. Önce izole ortamda doğrulayın.
HTML bağımsız dosya olarak açılır. Supabase URL ve yalnızca publishable
anahtarı uygulamanın bağlantı ayarlarına girilir. Varsayılan canlı bağlantı
bilgileri dağıtılan dosyadan çıkarıldı. Tarayıcı depolaması engelliyse dosyayı
yalnızca localhost üzerinden sunun. Anonim Auth açık olmalıdır.

## Dosyalar

- `GM_Masasi_A16_35_0_S02.html` bağımsız uygulama
- S-02 kimlik, onay/makbuz ve oyuncu görünürlük migration'ları
- `rpc-inventory.md` kaynak çağrı envanteri
- `fixture.sql`, `tests_v2.sql`, `tests_visibility_v1.sql`, `concurrency.cjs`, `auth-browser.cjs` izole testler
- `VISIBILITY_CONTRACT.md` oyuncu görünürlük kuralları ve eski kayıt politikası
- `.github/workflows/s02-ci.yml` izole PostgreSQL ve yerel Supabase testleri

## Akış

S-02 panelinde GM üye kimliğini girip karakteri inceler. İncelenen sürüm
değişirse onay reddedilir. GM beceri derecelerini 0, 1 veya 2 olarak girer.
GM hamle metni, yetenek, beceri ve avantaj durumuyla izin üretir.
Oyuncu aynı metin ve izinle zar atar. Tekrar istek aynı makbuzu döndürür.
Makbuz yalnızca aynı oyuncu, oda, tur, hamle ve karakter sürümünde tüketilir.
Kayıp yanıt için oyuncu kendi zarlarını getirip aynı izinle tekrar deneyebilir.
Eski üyelikler GM'nin ürettiği tek kullanımlık taşıma anahtarıyla taşınır.
Anahtarı vermeden önce oyuncunun kimliğini doğrulayın.

## Doğrulama ve sınırlar

CI testleri sentetik şema üzerinde çalışır. Bu şema üretim şemasının tam kopyası
değildir. S-01 ve V4 uyumluluğu gerçek şemanın izole kopyasında ayrıca sınanmalıdır.
Oyuncu görünürlük katmanı Külliyat/günlük kayıtlarını yayınlanana kadar gizler;
GM'nin ayrı bir public_world_state özeti yayımlaması gerekir. Bu migration'ın
GM yayınlama RPC'leri vardır, ancak mevcut A16.35.0 panelinde tam yayınlama UI'si
yoktur. Bu nedenle oyuncu görünürlük UX'i henüz son kabulden geçmemiştir.
Serbest zar yalnızca serbest ekranında açıktır. Eski mekanik zar çağrılarının
bir kısmı güvenli izin akışına bağlanana kadar açık hata verir. Bu yolların
tam geçişi ve gerçek oyun senaryoları henüz doğrulanmadı. Eski test/tanı
RPC'leri kapalıdır. Canlı Auth ayarı değiştirilmedi ve doğrulanamadı.

## Geri dönüş

Canlı uygulamadan önce mevcut fonksiyon izinlerini ve şemayı yedekleyin.
Sorunda yeni istemciyi durdurun. Önceki izinleri geri yüklemek eski kimlik
açığını geri getirebilir. S-01 migration'larını yeniden çalıştırmayın.
