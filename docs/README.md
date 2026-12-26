# GM Masası V5 — Entegre Test Arayüzü

Bu test kopyası A16.35.1 ana arayüzünü, S-02 oyuncu sohbetini ve V5 karşılaşma/inisiyatif panelini birlikte içerir.

**[GM Masası V5 test arayüzünü aç](https://cdn.jsdelivr.net/gh/RazielSekai/gm-masasi-cloud@feature/v5-full-integration-20261226/docs/s02/GM_Masasi_A16_35_1_V5_Test.html)**

Kaynak dalı: `feature/v5-full-integration-20261226`

Test sürümü ana Supabase projesine bağlanır. HTML içinde yalnızca browser'da kullanılabilen publishable key bulunur; private signing key, service-role ve Gemini API key bulunmaz.

CI kaynak/şema/iniyatif entegrasyonunu doğrular. Gerçek Gemini yanıtı için ana Supabase Edge Function Secrets içinde `GEMINI_API_KEY` gereklidir. Canlı Gemini ve çok oyunculu tarayıcı kabulü bu koşul olmadan PASS sayılmaz.
