# GM Orchestrator — konsolidasyon adayı

## Çalışma ilkeleri

- `verify_jwt = true` kalır; geçerli Supabase kullanıcı JWT'si zorunludur.
- Anonim kullanıcılar reddedilir. Yerel oynanabilir test paketinde GM, aynı Auth UID'sini koruyarak e-posta/parola kimliğine geçer.
- Test projesindeki Orchestrator genel `GM_NARRATOR_TEST_USER_IDS` listesine bağlı değildir. Odaya erişim, GM Context çağrısında `room_code + gm_key` üzerinden oda kapsamlı RPC ile doğrulanır. Yüksek entropili GM anahtarı tarayıcıya veya modele verilmez.
- `http://127.0.0.1:8000` yalnızca izole oynanabilir test için kesin origin olarak izinlidir; bu değişiklik üretim CORS listesi değildir.
- `GM_V4_WRITE_ENABLED` yalnızca izole `gm-masasi-gemini-test` projesinde sunucu tarafında etkinleştirilmiştir. Yerel kaynakta açıkça bir sunucu değişkeni olarak kalır.
- V4 yazma kapsamı kampanya/anlatı/hafıza alanlarıyla sınırlıdır; HP, XP, savaş, büyü, ekipman, envanter, para veya harita durumunu değiştirmez.
- NPC özel planlayıcısı ve Anlatı Yönetmeni oyuncuya dönük anlatıdan ayrıdır.

## Oynanabilir test durumu

Bu kaynak, A16.35.1 normal arayüzle test edilmek üzere düzenlenmiştir. `gm-orchestrator` v11 ve `gm-context` v5 yalnızca izole test Supabase projesine dağıtılmıştır. Ana oyun projesine deploy veya migration yapılmamıştır.

## Testler

Yerel Node 22+ ile:

```sh
node --experimental-strip-types --test supabase/functions/gm-orchestrator/handler.test.mjs
node --test tests/gm-v4-orchestrator/v4-adapter.test.mjs
node --experimental-strip-types --test supabase/functions/gm-orchestrator/narrative-director-v1.contract.test.mjs
node --import ../tools/deno-test-shim.mjs --experimental-strip-types --test supabase/functions/_shared/npc-personality.test.mjs
node --experimental-strip-types --test supabase/functions/gm-context/handler.test.mjs
node --experimental-strip-types --test supabase/functions/gm-narrator/handler.test.mjs
```

Bu birim/sözleşme testleri gerçek Gemini/tarayıcı/iki oyunculu kabul testi değildir.
