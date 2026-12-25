# GM Masası — Ana dal Edge Functions

Bu klasör `main` dalının kanonik sunucu kaynaklarını içerir. İstemci `s02/GM_Masasi_A16_35_1_S02.html` dosyasını kullanır.

`gm-orchestrator`, `gm-context` ve `gm-narrator` ana Supabase projesi `bfngnzjgozrlpaavlhjk` için hazırlanmıştır. Gizli değerler kaynak koda yazılmaz. Dağıtım ortamında `GEMINI_API_KEY` ve `GM_V4_WRITE_ENABLED` gibi gerekli secret/env değerleri Supabase Function Secrets üzerinden sağlanmalıdır.

`gm-orchestrator/index.ts` test ortamına özel sabit bir yazma izni içermez; `GM_V4_WRITE_ENABLED` yalnızca gerçek ortam değişkeninden okunur.

Bu kaynak aktarımı kullanıcı isteği uyarınca test ortamına veya test odalarına deployment yapmaz ve otomatik test çalıştırmaz. Ana dal, bundan sonraki geliştirmelerin tek kaynak noktasıdır.
