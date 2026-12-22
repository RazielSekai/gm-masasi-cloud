# GM Masası — S-01 Güvenli Snapshot Geçişi

Bu klasör S-01 Stage 2 cutover SQL'ini, kabul canary'sini, canlı doğrulama sorgusunu ve bağımsız HTML istemcisi için release gate'i içerir.

## Çalıştırma modeli: bağımsız HTML

GM Masası'nın şu anda yayımlanmış bir web sitesi veya zorunlu hosting adresi yoktur. Oyun, katılımcıların tarayıcıda açtığı bağımsız HTML dosyaları üzerinden yürütülür.

Bu nedenle S-01 için **host URL'si veya web deploy'u aranmayacaktır**. Bunun yerine GM ve bütün oyuncuların aynı onaylı HTML dosyasını kullandığı SHA-256 ile doğrulanmalıdır.

## Mevcut güvenlik durumu

Stage 1, Supabase projesinde şu migration'larla kayıtlıdır:

- 20261221232944_s01_secure_player_gm_snapshot_endpoints_v1
- 20261221233043_s01_fix_player_snapshot_jsonb_expression_v1
- 20261221233319_s01_hide_initiative_roll_components_v1

Yeni oyuncu uç noktası `dnd_get_player_snapshot_v1(room_code, invite_key)`, `room.gm_memory` yerine `room.public_state` döndürür. GM hafızası ayrı `dnd_get_gm_memory_v1(room_code, gm_key)` çağrısıyla alınır.

**Açık kalan kritik nokta:** Canlı `public.dnd_get_snapshot(text,text)` hâlâ eski tam-hafıza fonksiyonudur. Stage 2 uygulanana kadar anon ve authenticated tarafından çağrılabilir. S-01 henüz tamamlanmış değildir.

## Bağımsız HTML release gate

Onaylı aday istemci:

- Dosya: `GM_Masasi_A16_35_0_S01_GUVENLIK_GUNCELLEMESI.html`
- SHA-256: `6c318be6ad497241787b11e2e0576ae3a7cbb4169c261aa2299425835c832662`

Stage 2 öncesinde aşağıdaki koşulların tamamı sağlanmalıdır:

1. Şu anda tek kullanıcı varsa yalnızca senin bilgisayarındaki HTML dosyasının SHA-256 değerini doğrulamak yeterlidir. Birden fazla aktif katılımcı olduğunda, oyuna katılan herkes aynı hash değerine sahip dosyayı kullanmalıdır. Dosya adı tek başına yeterli değildir.
2. Her katılımcı eski GM Masası sekmelerini kapatmalı ve oyunu bu HTML dosyasını yeniden açarak başlatmalıdır. Eski sekme veya eski dosya açık kalmamalıdır.
3. Her katılımcı kendi yerel dosyasının hash'ini doğrulamalıdır. Windows PowerShell:
   `Get-FileHash ".\GM_Masasi_A16_35_0_S01_GUVENLIK_GUNCELLEMESI.html" -Algorithm SHA256`
4. Tek kullanıcı durumunda, mümkünse ayrı tarayıcı oturumlarında GM ve oyuncu akışları ayrı ayrı sınanmalıdır. İki rol için ayrı oturum açılamıyorsa bunu DOĞRULANAMADI olarak kaydet; ikinci bir kişinin bulunmasını şart koşma. Birden fazla katılımcı olduğunda en az bir GM ve bir oyuncu oturumuyla test yapılmalıdır.
5. Ağ çağrılarında oyuncu tarafının `dnd_get_player_snapshot_v1`, GM tarafının `dnd_get_gm_memory_v1` çağırdığı doğrulanmalıdır. A16.35.0 dosyasında `dnd_get_snapshot` çağrısı bulunmamalıdır.
6. Şu anda tek kullanıcıysan kendi hash ve yeni dosyayla açılış teyidin yeterlidir. Başka katılımcı oyuna katıldığında onun da aynı hash'i doğrulaması gerekir. Eski HTML kullanan aktif bir oturum bulunmamalıdır.

Yerel hash kontrolünü dosyayı alan kişiler yapar; bu doküman uzaktan tüm katılımcıların dosyalarını veya açık sekmelerini doğruladığını iddia etmez.

## Uygulama sırası

1. Bağımsız HTML release gate bölümündeki dağıtım, hash ve smoke-test koşullarını tamamla.
2. `02_stage2_legacy_snapshot_cutover.sql` migration'ını Supabase SQL Editor'de bir defa uygula.
3. Önce `04_verify_stage2_cutover.sql` salt okunur doğrulamasını çalıştır. Ardından `03_stage2_acceptance_canary.sql` senaryosunu çalıştır. Canary beklenen `S01_STAGE2_TEST_OK - FULL ROLLBACK` exception'ını üretmeli ve test odası hafızası boş kalmalıdır.

Bu repository dosyaları canlı Supabase'e otomatik uygulanmaz. Stage 2 migration'ı hâlâ bilinçli olarak uygulanmamıştır.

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

## Stage 2 uygulama yasağı

Aşağıdaki durumlarda Stage 2 uygulanmamalıdır:

- Şu anda aktif olan tek kullanıcı dışında eski HTML kullanan başka bir aktif oturum varsa; birden fazla katılımcı olduğunda bunlardan herhangi biri geçişi teyit etmediyse.
- GM ekranı yeni dosyayla yüklenemiyor ya da GM aktarımı çalışmıyorsa.
- Oyuncu snapshot'ı veya GM hafıza çağrısı başarısızsa.
- HTML hash'i onaylı adayla eşleşmiyorsa.

Stage 2 sonrası eski istemcilerin GM arayüzü bozulabilir; bu nedenle şu anda aktif olan bütün oturumlar yeni dosyaya geçmelidir. Şu an tek kullanıcıysan ikinci bir oyuncu bulman gerekmez; daha sonra katılan oyunculara aynı onaylı HTML dosyası verilir.
