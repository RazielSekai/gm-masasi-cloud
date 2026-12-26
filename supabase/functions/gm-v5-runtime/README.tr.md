# GM Masası V5 CORE-01A — Runtime kurulumu

Bu Edge Function, V5 encounter komutlarının tek giriş noktasıdır. V4 akışına yönlendirme yapmaz.

## Varsayılan güvenlik davranışı

- \`GM_V5_CORE_01A_ENABLED\` tam olarak \`true\` değilse komut \`V5_FEATURE_DISABLED\` ile reddedilir.
- V5 kapalıyken V4'e otomatik fallback yoktur.
- Runtime yalnızca anonim olmayan, geçerli Supabase kullanıcı JWT'sini kabul eder.
- GM oda yetkisi, mevcut \`dnd_get_gm_player_roster_v1\` RPC'si üzerinden sunucuda doğrulanır.
- Combat Owner'a yalnızca Runtime'ın imzaladığı \`GM_OWNER_API_V1\` isteği gönderilir.
- Runtime private signing JWK hiçbir zaman Combat Owner'a veya istemciye gönderilmez.

## Edge Function secret / environment değişkenleri

Runtime:
- \`GM_V5_CORE_01A_ENABLED\`: ilk kurulumda \`false\`; bütün kapılar doğrulanmadan \`true\` yapma.
- \`GM_V5_RUNTIME_ALLOWED_ORIGINS\`: virgülle ayrılmış, tam origin allowlist'i. Örnek biçim: \`https://oyun.example.com,http://127.0.0.1:8000\`. Yalnız gerçekten kullanılan origin'leri ekle.
- \`GM_V5_ATTESTATION_ALGORITHM\`: yalnız hedef Edge Runtime'da kabul testi kanıtlanan \`EdDSA\` veya \`ES256\`.
- \`GM_V5_RUNTIME_SIGNING_KEY_ID\`: Combat public-key registry'de kayıtlı \`kid\`.
- \`GM_V5_RUNTIME_PRIVATE_JWK\`: private JWK JSON. Yalnız Runtime secret olarak saklanır; repoya, migration'a, log'a veya Combat Owner'a konmaz.
- \`SUPABASE_URL\`, \`SUPABASE_ANON_KEY\` (ya da \`SUPABASE_PUBLISHABLE_KEY\`) ve \`SUPABASE_SERVICE_ROLE_KEY\`: Supabase ortam değişkenleri.

Combat Owner:
- \`GM_V5_CORE_01A_ENABLED\`: yalnız Owner endpoint de hazır olduğunda \`true\`.
- \`SUPABASE_URL\` ve \`SUPABASE_SERVICE_ROLE_KEY\`.

Her iki fonksiyonun \`verify_jwt = true\` ayarı korunmalıdır. Runtime istemciden kullanıcı JWT'si alır; Runtime → Combat çağrısı service-role JWT'si ve ayrıca imzalı attestation taşır.

## Public key ilk kaydı

Private key çiftini güvenli yerel ortamda üret. Yalnız public JWK'yi kaydet. Örnek SQL biçimi:

\`\`\`sql
select public.gm_v5_register_runtime_verification_key_v1(
  'runtime-key-2026-01',
  'ES256',
  '{"kty":"EC","crv":"P-256","x":"<PUBLIC_X>","y":"<PUBLIC_Y>","key_ops":["verify"]}'::jsonb,
  clock_timestamp(),
  null
);
\`\`\`

Yukarıdaki placeholder değerlerle komut çalıştırma. Gerçek public JWK, Runtime secret olarak saklanacak private JWK ile aynı key pair'den gelmelidir. Anahtar kaydı ve Runtime secret eşleşmeden Runtime imzalama yapmaz.

## Rotation

1. Yeni \`kid\` ve public key'i önce Combat registry'ye kaydet.
2. Yeni private JWK ve yeni \`kid\` ile Runtime secret'larını değiştir.
3. Eski key'i \`overlap\` durumuna geçir; \`not_after\` en az 150 saniye ileri olmalı (120 saniye azami attestation TTL + 30 saniye clock skew).
4. Overlap süresi bittikten sonra eski key'i \`retired\` yap.
5. Şüpheli anahtar için \`revoked\` işlemi hemen uygulanır; revoked/retired anahtar yeniden aktifleştirilemez.

## Açık dağıtım kapısı

Bu repodaki Deno 2 CI imza testleri algoritma adaylarını doğrular; gerçek Supabase Edge Runtime dağıtım sürümünü kanıtlamaz. Hedef Supabase projesinde seçilen algoritmanın sign/verify smoke testi ve key lifecycle doğrulanmadan iki fonksiyonda da V5 flag'i açma. Bu dosya dağıtım veya canlı migration yapmaz.
