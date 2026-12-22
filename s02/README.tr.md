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
- `fixture.sql`, `tests_v2.sql`, `tests_visibility_v1.sql`, `concurrency.cjs`, `auth-browser.cjs` sentetik/yerel testler
- `production_s01_compat.sql` ve `tests_visibility_s01_compat.sql`: canlı S-01'den alınan beş temel tablonun kısıtları ile gerçek `get_snapshot_base_v1` / `project_public_state_v1` fonksiyon gövdelerini kullanan, verisiz uyumluluk testi
- `s02_gm_visibility_content` GM RPC'si ve paneldeki **Külliyat ve Günlük yayınlama** alanı: gizli/parti/oyuncu özel görünürlüğü ve ayrı oyuncu dünya özeti yayını
- `s02_gm_visibility_content` GM RPC'si ve paneldeki **Külliyat ve Günlük yayınlama** alanı: gizli/parti/oyuncu özel görünürlüğü ve ayrı oyuncu dünya özeti yayını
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

CI iki ayrı veritabanı kullanır. Mevcut S-02/Auth testleri sentetik fixture üzerinde kalır. Ek uyumluluk adımı, canlı S-01'den salt okunur incelenen beş temel tablonun kolon/kısıt/FK yapısını ve gerçek S-01 snapshot/projeksiyon fonksiyon gövdelerini verisiz bir PostgreSQL veritabanında kurar; ardından üç S-02 migration'ını ve iki oyunculu görünürlük testini çalıştırır. Bu, S-02'nin dokunduğu S-01 yüzeyini sınar; tüm V4/narrative tablolarının veya bütün üretim şemasının eksiksiz dump'ı değildir.
Oyuncu görünürlük katmanı Külliyat/günlük kayıtlarını yayınlanana kadar gizler;
GM panelindeki yayınlama alanı kayıtları sunucu RPC'sinden yükler; Külliyat ve Günlük satırlarını gizli/parti/tek oyuncu özelinde değiştirmeyi ve dünya özetini ayrı yayımlamayı sağlar. HTML sözdizimi ve iki oyunculu tarayıcı kabul testi CI'da doğrulanmalıdır.
Serbest zar yalnızca serbest ekranında açıktır. Eski mekanik zar çağrılarının
bir kısmı güvenli izin akışına bağlanana kadar açık hata verir. Bu yolların
tam geçişi ve gerçek oyun senaryoları henüz doğrulanmadı. Eski test/tanı
RPC'leri kapalıdır. Canlı Auth ayarı değiştirilmedi ve doğrulanamadı.

## Geri dönüş

Canlı uygulamadan önce mevcut fonksiyon izinlerini ve şemayı yedekleyin.
Sorunda yeni istemciyi durdurun. Önceki izinleri geri yüklemek eski kimlik
açığını geri getirebilir. S-01 migration'larını yeniden çalıştırmayın.
