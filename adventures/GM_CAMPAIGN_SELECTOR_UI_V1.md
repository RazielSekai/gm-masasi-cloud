## GM Masası — GM Kampanya Seçicisi V1

### Arayüz yeri

Üretim arayüzü `s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html` içindeki Oyun Yöneticisi panelinde `Kayıtlı Kampanyalar` kartı bulunur. Oda kurucusu/GM, kalıcı Supabase hesabını doğruladıktan sonra `Kampanyaları yükle` düğmesini kullanır. Kart en fazla 100 kayıtlı kampanya için başlık, kampanya ID/sürümü, dünya ID/sürümü ve başlangıç macera modülünü gösterir.

### Yetki

Kampanya dizini ve atama işlemleri `gm-adventure-admin` Edge Function'ına gönderilir. Tarayıcı mevcut Supabase kullanıcı JWT'sini, oda kodunu ve GM capability anahtarını (`gm_key`) gönderir. Server önce kalıcı kullanıcı oturumunu doğrular, sonra mevcut `dnd_get_gm_player_roster_v1` RPC'si ile oda kodu + GM anahtarı ikilisini doğrular. Oyuncu `invite_key` bu işlemlerde kullanılmaz.

Arayüzde sadece GM paneli bulunur. Oyuncu davet ekranında kampanya listesi veya kampanya atama kontrolü render edilmez. Oda oluşturma ve oyuncunun davet bağlantısıyla katılması aynı şekilde kalır.

### Atama davranışı

GM bir kayıtlı kampanyanın `Bu odaya ata` düğmesine basınca ikinci bir onay ister. Server manifestoyu ve tüm private paket bağımlılıklarını ham bayt SHA-256, paket şemaları, metadata registry ve çapraz referanslar üzerinden doğrular. Ardından bir transaction oda-kampanya atamasını ve başlangıç macera cursor'ını oluşturur. Aynı atama tekrarlandığında idempotent sonuç döner; oda farklı kampanyaya atanmışsa conflict döner.

Atamadan sonra arayüz gerçek aktif düğüm adını `get_context` üzerinden yüklemeye çalışır. Atama başarılı olduktan sonra bağlam yenilemesi başarısız olsa bile, UI atamayı geri almaya veya ikinci kez oluşturmaya çalışmaz; durum mesajı ile tekrar yükleme olanağı bırakır.

### Anonim / kalıcı hesap

GM panelinde mevcut anonim Supabase oturumunu aynı kullanıcı kimliğini koruyarak kalıcı hesaba dönüştüren mevcut e-posta/parola ve e-posta doğrulama akışı zaten vardır. Kampanya seçicisi bu dönüşüm tamamlanmadan çalışmaz; düğmeye basıldığında açıklayıcı yetki hatası gösterir. Hesap dönüşüm akışı bu geliştirme kapsamında yeniden yazılmadı.

### Henüz desteklenmeyen işler

- Kullanıcıya açık paket içe aktarma/yayınlama ekranı yoktur. Kampanya listesi yalnızca güvenilir server-side import/publish yolu ile registry'ye eklenmiş kayıtları gösterir.
- Private Storage bucket canlı projede oluşturulmadı.
- Dört migration araştırma dalında disposable PostgreSQL 17 acceptance testinden geçti; canlı Supabase'e uygulanmadı.
- `gm-adventure-admin` deploy edilmedi.
- `GM_ADVENTURE_CONTEXT_ENABLED` varsayılan kapalıdır; canlı kaynaklar deploy edilip smoke-test edilmeden açılmamalıdır.
- Seçici kampanyayı ve başlangıç cursor'ını kurar; macera geçişlerini otomatik commit etmez. Birinci bölümdeki 30 geçişin completion policy eksikliği devam eder.
