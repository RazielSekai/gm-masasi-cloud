# GM Masası — Ana Dal Kanonik Kaynak

**Kanonik dal:** `main`  
**Oyun arayüzü:** `s02/GM_Masasi_A16_35_1_S02.html`  
**Supabase proje referansı:** `bfngnzjgozrlpaavlhjk`

Bu commit, A16.35.1 normal oyun arayüzünü ana dala taşır. Ana HTML'in varsayılan Supabase URL'si ve publishable key'i ana projeye ayarlanmıştır; tarayıcı depolama anahtarları eski GM Masası anahtarlarıyla uyumludur.

## Kanonik sunucu kaynakları

- `supabase/functions/gm-orchestrator`: Gemini Oyun Yöneticisi, V4 yazma adaptörü ve NPC Personality entegrasyonu.
- `supabase/functions/gm-context`: güvenli oyun bağlamı ve araç yönlendirme.
- `supabase/functions/gm-narrator`: oyuncuya dönük anlatı üretimi.
- `supabase/functions/_shared`: NPC Personality V1 ortak sözleşmesi.
- `supabase/migrations`: ana oyun şeması, V4/Narrative, NPC ve S-02 kaynak değişiklikleri.

`gm-orchestrator/index.ts` yalnızca gerçek Supabase ortam değişkenlerini okur. Test projesine özel sabit yazma geçidi ana dala alınmamıştır. Efe test köprüsü, test giriş ekranı, localhost test sunucusu, test projesi URL'si ve test verisi bu kanonik kaynak setine dahil değildir.

## Dağıtım notu

Bu commit kaynak kodunu ve ana dalın kanonik dosya yollarını günceller. Bu işlem sırasında Supabase Edge Function dağıtımı, migration uygulaması, secret değişikliği veya otomatik test çalıştırması yapılmamıştır. Ana projeye canlı dağıtım için `GEMINI_API_KEY`, `GM_V4_WRITE_ENABLED` ve ilgili Supabase Function Secrets ana projede yapılandırılmalıdır. Gizli anahtarlar kaynak koda eklenmez.

**Geliştirme kuralı:** Bundan sonraki arayüz, motor ve entegrasyon düzeltmeleri doğrudan `main` üzerinde birleştirilir. Test ortamı veya paralel bir test sürümü kullanılmaz.
