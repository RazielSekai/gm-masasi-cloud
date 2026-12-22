# GM Masası — S-01 Güvenli Snapshot Geçişi

Bu klasör S-01 Stage 2 cutover SQL'ini, kabul canary'sini ve canlı doğrulama sorgusunu içerir.

## Mevcut güvenlik durumu

Stage 1, Supabase projesinde şu migration'larla kayıtlıdır:

- 20261221232944_s01_secure_player_gm_snapshot_endpoints_v1
- 20261221233043_s01_fix_player_snapshot_jsonb_expression_v1
- 20261221233319_s01_hide_initiative_roll_components_v1

Yeni oyuncu uç noktası dnd_get_player_snapshot_v1(room_code, invite_key), room.gm_memory yerine room.public_state döndürür. GM hafızası ayrı dnd_get_gm_memory_v1(room_code, gm_key) çağrısıyla alınır.

**Açık kalan kritik nokta:** Canlı public.dnd_get_snapshot(text,text) hâlâ eski tam-hafıza fonksiyonudur. Stage 2 uygulanana kadar anon ve authenticated tarafından çağrılabilir. S-01 henüz tamamlanmış değildir.

## Uygulama sırası

1. GM_Masasi_A16_35_0_S01_GUVENLIK_GUNCELLEMESI.html dosyasını ana uygulama HTML'i olarak yayımla. Kaynak dosyanın SHA-256 değeri şu olmalıdır:
   6c318be6ad497241787b11e2e0576ae3a7cbb4169c261aa2299425835c832662
2. Canlı host URL'sinden gerçekten sunulan HTML'in hash'ini alıp karşılaştır. Dosya adı veya deploy panelindeki yayın durumu tek başına kanıt değildir.
3. GM ve tüm oyuncu oturumlarını sert yenile. Oyuncu snapshot'ının yeni RPC'yi, GM tarayıcısının da dnd_get_gm_memory_v1 çağrısını kullandığını; GM aktarımının çalıştığını doğrula.
4. 02_stage2_legacy_snapshot_cutover.sql migration'ını Supabase SQL Editor'de bir defa uygula.
5. Önce 04_verify_stage2_cutover.sql salt okunur doğrulamasını çalıştır. Ardından 03_stage2_acceptance_canary.sql senaryosunu çalıştır. Canary beklenen S01_STAGE2_TEST_OK - FULL ROLLBACK exception'ını üretmeli ve test odası hafızası boş kalmalıdır.

## Yerel sözleşme testleri

Repo kökünden şu komutu çalıştır:

`node --test SECURITY/S01/test_stage2_contract.mjs`

Testler Node.js yerleşik test runner'ını kullanır; ek bağımlılık gerekmez. SQL'in canlı PostgreSQL üzerinde çalıştırıldığı anlamına gelmez.

## Stage 2 güvenlik özellikleri

- Eski RPC adı ve imzası korunur; çağrı artık tam GM hafızası döndürmez.
- Sarmalayıcı SECURITY INVOKER çalışır ve kendisi ayrıcalık yükseltmez.
- Oda/davet anahtarı doğrulaması ve güvenli projeksiyon Stage 1 oyuncu RPC'sinde kalır.
- PUBLIC EXECUTE kaldırılır; uygulama geçiş modeli nedeniyle anon ve authenticated rollerine açıkça EXECUTE verilir.
- Eski, GM hafızasını açığa çıkaran fonksiyon tanımını geri yüklemeyin. Sorun olursa güvenli sarmalayıcıyı düzeltip ileri migration uygulayın.

## Testlerin kapsadığı alan

- Eski RPC adı üzerinden GM hafızası dönmemesi.
- Oyuncu RPC'sinin GM hafızası döndürmemesi.
- Ortak görev bilgisinin korunması; kişisel görev/NPC özel bilgilerinin gizlenmesi.
- Partinin farkında olmayan düşmanın ve inisiyatif zar/değiştirici ayrıntılarının gizlenmesi.
- GM anahtarıyla tam hafızaya erişim ve yanlış anahtarın reddi.
- Legacy sarmalayıcının SECURITY INVOKER olması ve PUBLIC EXECUTE almaması.

## Bilinçli olarak ayrı bırakılan görünürlük işi

Stage 1 ve Stage 2 gm_memory alanını ayırır; ancak aşağıdaki veriler için ayrıca alan seviyesinde görünürlük sözleşmesi gerekir:

- dnd_atlas_entries.details, status ve quotes gibi Külliyat alanları.
- Oyuncu character JSON içindeki backstory, bonds, ideals, flaws ve diğer rol yapma alanları.
- Kaynak GM mesajına bağlı olmayan Günlük olayları.

A16.35.0 istemcisi Külliyat ve oyuncu karakterlerini ortak parti görünümünde kullanır. Bu alanları topluca gizlemek mevcut ekranı bozabilir. Bunlar için GM yayınlama kontrolü ve alan seviyesinde görünürlük ayrı bir değişiklik olmalıdır; Stage 2 cutover'a karıştırılmamalıdır.

## Yayın kanıtı olmadan uygulanmamalı

Bu PR dosyaları sürümler ve incelenebilir hâle getirir; canlı Supabase'e migration uygulamaz ve hosting'e deploy etmez. Canlı HTML hash'i doğrulanmadan Stage 2 uygulanması, eski istemcilerin GM hafızasına erişimini keserken eski GM arayüzünü bozabilir.
