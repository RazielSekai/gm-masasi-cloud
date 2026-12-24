# Efe — GM Masası mevcut arayüzüyle NPC Personality Engine V1 testi

Bu paket YENİ BİR OYUN ARAYÜZÜ DEĞİLDİR. GM Masası'nın mevcut
`s02/GM_Masasi_A16_35_0_S02.html` A16.35 arayüzünü kullanır.

## Efe'nin bilgisayarında bir defalık hazırlık

Aynı klasöre şu üç dosyayı koy:

1. `GM_Masasi_A16_35_0_S02.html`
2. `serve-efe-test.cjs`
3. `Efe-GM-Masasini-Baslat.cmd`

Node.js veya Python 3 kurulu olmalı. PowerShell açmana gerek yok. Başlatıcı önce Node.js'i dener, sonra Python'u.

`Efe-GM-Masasini-Baslat.cmd` dosyasına çift tıkla. Tarayıcı otomatik açılır:
`http://127.0.0.1:8000/`

Komut penceresini açık bırak. Oyunu durdurmak istediğinde pencereyi kapatabilirsin.

## Oyuna giriş

1. GM Masası'nın kendi giriş kartında Efe'nin daha önce oluşturduğu e-posta ve parola ile giriş yap.
2. Ana ekranda “Bir odaya katıl” bölümünde Efe test odasının kodu ve davet anahtarı önceden doldurulmuş olacak.
3. Oyuncu adı Efe olarak gelir. “Odaya katıl” düğmesine bas.
4. Mevcut GM Masası karakter ve macera ekranı açılmalı. Efe'nin test karakteri önceden o oda kaydına bağlandı.

Bu test sürümü izole `gm-masasi-gemini-test` projesine sabitlenmiştir. Önceki tarayıcıdaki farklı proje ayarını veya eski oda oturumunu devralmaz.

## Oyun akışı

- Oyuncu konuşması / serbest sohbet, mevcut sohbet alanından gönderilir.
- Oyuncu hamlesi, mevcut hamle alanından gönderilir.
- Test projesinde bu gönderimler sunucu köprüsünden gerçek Gemini GM Orchestrator'a gider.
- GM_UPDATE_V4 yazımı doğrulandıktan sonra mevcut `dnd_publish_gm_reply_v2` RPC'si yanıtı S-02 `dnd_messages` akışına ekler ve turu ilerletir.
- Böylece yanıt yeni bir ekranda değil, mevcut macera sohbetinde görünür.
- GM anahtarı tarayıcıya gönderilmez. Tarayıcı yalnızca kendi Auth oturumunu ve oda davet anahtarını kullanır.
- `gm-player-bridge` platform `verify_jwt` kontrolünü kapalı kullanır çünkü tarayıcı `OPTIONS` ön isteği için CORS geçidi gerekir; handler her POST isteğinde Auth JWT'sini Supabase Auth üzerinden doğrular, anonim oturumu reddeder ve test allowlist'ini kontrol eder. `gm-orchestrator` ve `gm-context` fonksiyonlarının JWT kontrolü açık kalır.

## Bu turun test kapsamı

Bu seansın hedefi NPC Personality Engine V1'dir:
- Önemli ve adı olan yeni bir NPC ile tanış.
- Birkaç tur konuş, soru sor, pazarlık et veya itiraz et.
- NPC'nin tavrının ve konuşma biçiminin tutarlı olup olmadığını gözlemle.
- Daha sonra aynı NPC ile tekrar konuşup kişiliğinin korunup korunmadığını kontrol et.
- NPC'nin bilmediği özel bilgileri açıklayıp açıklamadığına dikkat et.

**Bu test tam D&D mekanik kabul testi değildir.** Genel zar, savaş, hasar, büyü çözümleme ve envanter eylemleri bu Gemini bağlantısında açılmış değildir. Bu testte ağırlıklı olarak sosyal ve anlatı hamleleri yap; sistemden henüz açılmamış mekanik sonuçları bekleme.

## Hata olursa ne gönderilecek?

Yalnızca:
- Ekrandaki hata kodu/metni,
- hata oluşan hamle,
- mümkünse o andaki GM yanıtı.

E-posta parolası, JWT, publishable key, davet anahtarı veya GM anahtarı paylaşma.

## Teknik sınır

Bu arayüz değişikliği ve S-02 test migration'ları yalnızca izole test projesi içindir.
Canlı/ana Supabase projesine, canlı odalara veya gerçek kampanya verilerine uygulanmaz.
NPC Personality Engine V1'in gerçek Gemini oyun turu henüz Efe'nin tarayıcısında
uçtan uca doğrulanmış sayılmaz; ilk başarılı tur ve ardından NPC profilinin V4
hafızasına yazıldığının read-back doğrulaması beklenir.
