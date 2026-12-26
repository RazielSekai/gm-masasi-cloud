# GM Masası V5 — Tam Entegre Test Arayüzü

A16.35.1 ana arayüzünde şu modüller aynı oda deneyiminde yer alır: S-02 oyuncu sohbeti, V5 imzalı anlatı hattı, karşılaşma/inisiyatif paneli ve S-02 kalıcı kayıtlı Sahne/Mekân sekmesi.

**[GM Masası V5 test arayüzünü aç](https://cdn.jsdelivr.net/gh/RazielSekai/gm-masasi-cloud@feature/v5-full-integration-20261226/docs/s02/GM_Masasi_A16_35_1_V5_Test.html)**

Kaynak dalı: `feature/v5-full-integration-20261226`

Canlı Supabase projesine bağlanır. HTML yalnızca publishable key içerir; private signer, service-role veya Gemini secret içermez.

GitHub CI #51948469181 ve PostgreSQL 17 sahne kabul testi #51947583874 geçti. Gerçek Gemini turu için `GEMINI_API_KEY` Supabase Edge Function Secrets içinde mevcut olmalı; bu secret'ın mevcut olup olmadığı bu bağlantıdan doğrulanamıyor. Gerçek çok oyunculu tarayıcı kabulü henüz yapılmadı.
