# S-02 kurulum ve geri dönüş

Bu değişiklik canlı veritabanına uygulanmamıştır. Önce yerel Supabase üzerinde
doğrulayın. Supabase Auth ayarlarında anonim oturum açmayı etkinleştirin.
Anonim oturum tarayıcı depolamasında korunur. Depolama silinirse GM üzerinden
tek kullanımlık taşıma gerekir. Yeni kullanıcıya mevcut üye kimliğini vermeyin.

## Kurulum

1. Yerel Supabase projesine mevcut şemayı ve S-01 altyapısını yükleyin.
2. S-02 migration dosyasını yalnızca yerel ortamda çalıştırın.
3. HTML prototipini ve `s02/client.js` dosyasını birlikte sunun. İstemci
   Supabase v2 kullanır. Anonim oturum açma başarısızsa işlem durur.
4. Eski oyuncular için GM, `s02_issue_claim` ile üyeye özel kısa ömürlü
   anahtar üretir. Kimlik dışarıdan doğrulandıktan sonra oyuncu
   `s02_claim` çağrısını kendi oturumuyla yapar. Ortak davet anahtarı taşıma
   yetkisi vermez.
5. GM, karakteri kontrol ederek `s02_approve_sheet` ile beceri derecelerini
   onaylar. Dereceler 0, 1 veya 2 olur. Karakter değişince yeniden onay gerekir.
   Onaylı kopya zar hesabında kullanılır. GM beceri ve yetenek eşleşmesini
   2014 kurallarına göre seçer.
6. GM `s02_permit` ile hamle UUID'si, üye, yetenek, isteğe bağlı beceri ve
   avantaj durumu için izin üretir. Oyuncu izin kimliğini kullanır. Makbuz
   yalnızca aynı üye, oda, hamle ve tur için bir kez tüketilir.

## Geçiş

Eski dnd RPC'leri ve doğrudan tablo erişimi kapatılır. Eski istemciler
yazma yapamaz. GM RPC'leri kendi anahtarlarını doğrulamaya devam eder.
Önce yeni istemciyi ve taşıma akışını hazırlayın. GM onayı ve izin üretimi
şimdilik RPC üzerinden yapılır. Serbest zar ve hızlı istatistik ekranları
bu sürümde yeni mekanik akışa bağlanmamıştır.

## Geri dönüş

Canlıya geçişten önce şema ve izinlerin yedeğini alın. Sorun halinde yeni
istemciyi durdurun, yedeklenen izinleri ve işlev tanımlarını kontrollü biçimde
geri yükleyin. Eski yazma izinlerini açmak eski kimlik açığını geri getirir.
S-01 migration'larını yeniden çalıştırmayın.

## Test

Testler yalnızca geçici yerel veritabanında çalıştırılmalıdır. Canlı oda
verilerine dokunmayın. Yerel Supabase SQL bağlantısında
`psql "$LOCAL_DB_URL" -v ON_ERROR_STOP=1 -f s02/tests.sql` çalıştırın.
Eşzamanlı tüketim ve tarayıcı oturum testleri ayrıca yerel ortam gerektirir.

