# S-02 teknik notları · tarihî A16.35.0 geçiş kaydı

> **Test ve oyuncu kabulü için tek resmî arayüz:** [GM Masası A16.35.1 · S-02 canlı arayüzünü aç](https://cdn.jsdelivr.net/gh/RazielSekai/gm-masasi-cloud@a6614050e97ed73be9d5259aec93933c3eea5bb4/s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html)
>
> Güncel testlere bu bağlantıdan veya `/s02/index.html` yönlendirmesinden girin. Eski `GM_Masasi_A16_35_1_S02.html` ve `GM_Masasi_A16_35_0_S02.html` dosyaları tarihî kaynak/fixture niteliğindedir; test arayüzü olarak açılmamalıdır. Eski V5 test adresi de tek güncel arayüze yönlendirilir.

Bu belgenin devamı A16.35.0 dönemindeki teknik geçişin tarihî notlarını korur. Buradaki eski dağıtım ve doğrulama uyarıları güncel canlı arayüzün yayın durumunu tanımlamaz.

## Dosyalar

- `GM_Masasi_A16_35_0_S02.html`: S-02 kimlik/zar akışı ve GM yayınlama panelini içeren bağımsız uygulama.
- S-02 kimlik, onay/makbuz ve oyuncu görünürlük migration'ları.
- `rpc-inventory.md`: kaynak HTML'deki RPC çağrı envanteri.
- `fixture.sql`: canlı S-01'de salt okunur incelenen ilgili tabloların kolon, nullability, check, FK, indeks ve RLS sözleşmesini; gerçek `get_snapshot_base_v1`, `project_public_state_v1`, oyuncu snapshot ve günlük arşiv fonksiyonlarını içeren verisiz PostgreSQL test tabanı. Üretim satırı veya kimlik bilgisi içermez. Kapsam dışı mekanik yardımcı RPC'ler test stub'ıdır.
- `tests_v2.sql`, `tests_visibility_s01_compat.sql`, `concurrency.cjs`: kimlik/makbuz, iki oyuncu + ayrı GM görünürlük ve eşzamanlılık testleri.
- `auth-browser.cjs`, `html-check.cjs`: yerel Auth/tarayıcı kabulü ve tek dosyalık HTML sözdizimi/UI işaretçisi kontrolü.
- `inline.js`: bağımsız HTML içine gömülen S-02 istemci katmanı.
- `VISIBILITY_CONTRACT.md`: oyuncu görünürlük kuralları ve eski kayıt politikası.
- `.github/workflows/s02-ci.yml`: izole PostgreSQL ve yerel Supabase Auth/tarayıcı CI akışı.

## Akış

S-02 panelinde GM üye kimliğini girip karakteri inceler. İncelenen sürüm
değişirse onay reddedilir. GM beceri derecelerini 0, 1 veya 2 olarak girer.
GM hamle metni, yetenek, beceri ve avantaj durumuyla izin üretir.
Oyuncu aynı metin ve izinle zar atar. Tekrar istek aynı makbuzu döndürür.
Makbuz yalnızca aynı oyuncu, oda, tur, hamle ve karakter sürümünde tüketilir.
Kayıp yanıt için oyuncu kendi zarlarını getirip aynı izinle tekrar deneyebilir.
Eski üyelikler GM'nin ürettiği tek kullanımlık taşıma anahtarıyla taşınır.
Anahtarı vermeden önce oyuncunun kimliğini doğrulayın.

GM panelindeki **Sohbet ve anlatı / Külliyat / Günlük yayınlama** alanı,
görünürlük envanterini GM anahtarıyla sunucu RPC'sinden yükler. Mesaj, Atlas
ve Günlük kayıtları gizli, partiye açık veya tek oyuncuya özel ayarlanabilir.
Mesaj kartları en fazla 240 karakterlik önizleme taşır; tam arşiv metni bu
envanterden dönmez. Dünya özeti ayrı yayımlanır; ham `world_state` oyuncu
snapshot'ına aktarılmaz. Oyuncu oturumunda bu panel gösterilmez.

## Doğrulama ve sınırlar

PostgreSQL CI işi, `fixture.sql` ile kurulan canlı S-01 sözleşme yüzeyine
üç S-02 migration'ını uygular; kimlik/makbuz, eşzamanlılık ve S-01 snapshot
zincirini kullanan iki oyuncu + ayrı GM görünürlük testlerini çalıştırır.
Ayrı yerel Supabase işi anonim Auth, GM yayınlama paneli, oyuncu tarafındaki
görünürlük ve zar makbuzu akışını tarayıcıda sınar. `html-check.cjs`, dağıtılan
tek HTML dosyasındaki gömülü script'leri ve yayınlama UI işaretçilerini denetler.

`tests_v2.sql`, eski bir oda üyeliğinin GM tarafından üretilen 15 dakikalık
tek kullanımlık taşıma anahtarıyla yeni Auth kimliğine bağlanmasını; yanlış GM
anahtarının ve aynı taşıma anahtarının ikinci kez kullanımının reddini de sınar.

Bu, S-02'nin dokunduğu beş temel S-01 tablosu ile snapshot/projeksiyon/arşiv
fonksiyonlarının verisiz sözleşme testidir; bütün üretim veritabanının dump'ı
değildir. Tüm V4/narrative tabloları, kapsam dışı mekanik RPC'ler, gerçek oyun
senaryoları ve canlı Auth ayarları henüz tam doğrulanmadı.

İstemci RPC yönlendiricisi kapalı varsayılanla çalışır: oda/oyuncu işlemleri
S-02 RPC'lerine çevrilir; PR #9 SQL grant listesindeki GM/V4/anlatı ve
Karakter Kütüphanesi çağrıları ayrı GM/Library anahtar kontrolleriyle
bırakılır; bu listenin dışındaki eski `dnd_*` uçları reddedilir.
`dnd_roll_dice` mekanik çağrıları özellikle kapalıdır. Şu anki S-02 makbuz
motoru GM'nin yetkilendirdiği yetenek/beceri kontrollerini kapsar; tüm saldırı,
hasar, kurtarma, büyü ve eşya zarlarının genelleştirilmiş güvenli zar isteğine
taşınması ayrı savaş-motoru entegrasyon işidir. Bu nedenle canlıda tüm eski
mekanik zar akışlarının hazır olduğu iddia edilmiyor. Bu PR taslaktır; canlıya
uygulanmamıştır.

## Geri dönüş

Canlı uygulamadan önce mevcut fonksiyon izinlerini ve şemayı yedekleyin.
Sorunda yeni istemciyi durdurun. Önceki izinleri geri yüklemek eski kimlik
açığını geri getirebilir. S-01 migration'larını yeniden çalıştırmayın.
