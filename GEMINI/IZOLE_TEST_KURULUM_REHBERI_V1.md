# Gemini Orchestrator — İzole Test Kurulumu V1

**Durum:** Yalnızca yeni ve boş gm-masasi-gemini-test Supabase projesi içindir. Canlı projeye uygulanmaz.  
**Kod dalı:** test/gemini-engine-e2e-contract-20261222  
**Test Project Ref:** hpwgkkmxegevrtfjqkyc  
**Migration sırası:**
1. 20261222190000_gm_gemini_test_readonly_bootstrap.sql
2. 20261222200000_gm_context_readonly_v1.sql

## 0. Değişmez güvenlik sınırı

- Yalnızca yukarıda adı geçen yeni/izole Supabase test projesini kullan.
- CLI komutlarında hedefi her zaman --remote=TEST_REF ile açıkça belirt.
- Canlı projeyi, canlı oda kodlarını veya gerçek oyuncu hesaplarını test girdisi olarak kullanma.
- --no-verify-jwt, --prune, çıplak supabase db push veya çıplak supabase functions deploy kullanma.
- Gemini API key, GM key, JWT, DB parolası veya erişim token'ını sohbete/GitHub dosyasına koyma.
- gm_key yalnızca orchestrator isteğinde bulunur; Gateway'e sunucu tarafında aktarılır, Gemini'ye gönderilmez.
- **Bu kurulum tam GM Masası veritabanı değildir.** İlk migration sadece bağlam/arşiv testlerinin gerektirdiği dar, sentetik ve salt-okunur test şemasını kurar. Savaş, zar, büyü, envanter, para, V4 yazma ve mevcut kampanya verileri bu projeye aktarılmaz.
- dnd_get_gm_memory_v1 burada yalnızca A16.35 GM hafıza okuma sözleşmesiyle uyumlu test-only RPC'dir; canlı S-01 fonksiyonunun birebir üretim migration'ı olduğu iddia edilmez. Bu test bootstrap'ı canlı projeye kesinlikle uygulanmamalıdır.

## 1. Doğru kod dalı

Bu dal, güncel PR #23 Context Gateway güvenlik düzeltmelerinin üzerine PR #24 Orchestrator'ı ve boş test projesi bootstrap'ını içerir.

```bash
git fetch origin
git switch --detach origin/test/gemini-engine-e2e-contract-20261222
```

CLI sürümünü kontrol et:

```bash
supabase --version
supabase login
```

Komutlarda hedefi açıkça ver; terminalin bağlı bulunduğu projenin otomatik olarak doğru hedef olduğunu varsayma.

## 2. Hedefi doğrula ve migration'ları uygula

Bu test projesinin ref'i:

```text
hpwgkkmxegevrtfjqkyc
```

Önce hedef migration durumunu oku:

```bash
supabase migration list --remote=hpwgkkmxegevrtfjqkyc
```

Boş projede beklenen uygulama migration'ları yalnızca şunlardır:

- 20261222190000_gm_gemini_test_readonly_bootstrap
- 20261222200000_gm_context_readonly_v1

Liste beklenmeyen eski/başka migration'lar gösterirse veya komut hedefin bu test projesi olduğunu açıkça göstermiyorsa **dur**. Önce hedef ve migration geçmişi düzeltilmelidir.

Hedefin gm-masasi-gemini-test olduğunu ve yalnızca yukarıdaki iki migration'ın uygulanacağını doğruladıktan sonra:

```bash
supabase db push --remote=hpwgkkmxegevrtfjqkyc
```

CLI'nin gösterdiği hedefi ve migration listesini tekrar kontrol etmeden onaylama. Beklenen sıra bootstrap, sonra Gateway read-only migration'dır.

## 3. Sentetik test odasını oluştur

İki migration başarıyla uygulandıktan sonra:

1. [Test projesinin SQL Editor'ünü aç](https://supabase.com/dashboard/project/hpwgkkmxegevrtfjqkyc/sql/new).
2. Repo içindeki GEMINI/GEMINI_TEST_ROOM_SEED_V1.sql dosyasının tamamını SQL Editor'e yapıştır.
3. **Bir kez** çalıştır.
4. Sonuç satırındaki room_code ve gm_key değerlerini kendi yerel güvenli notuna kaydet. gm_key tekrar görüntülenmeyebilir; sohbete veya GitHub'a yapıştırma.

Script yalnızca GME2E01 kodlu sentetik test odasını, bir test oyuncusunu, bir NPC'yi, bir görevi/ipucunu ve benzersiz arşiv deneme kayıtlarını oluşturur. Tekrar çalıştırılırsa çakışmayı önlemek için hata verir. Script yalnızca bu test projesinde çalıştırılmalıdır.

## 4. Anonim olmayan test Auth kullanıcısı

Supabase Dashboard'da test projesine ait Authentication > Users bölümünden ayrı bir kullanıcı oluştur. Anonim oturum kullanma. Bu kullanıcıyla giriş yapıp geçerli bir access JWT alabilmelisin.

Kullanıcının UUID'sini kendin al ve yalnızca aşağıdaki secret içine ekle; bana gönderme.

## 5. İzole proje secrets

Aşağıdaki değişkenleri Git'e eklenmeyen yerel bir dosyada (ör. repo dışındaki .env.gm-test) tut:

```dotenv
GEMINI_API_KEY=<Gemini API key>
GEMINI_MODEL=gemini-3.1-flash-lite
GM_NARRATOR_TEST_USER_IDS=<non-anonymous test Auth user UUID>
GM_CONTEXT_ALLOWED_ORIGINS=https://<isolated-app-origin>
```

Dosyayı yalnızca bu test projesine yükle:

```bash
supabase secrets set --remote=hpwgkkmxegevrtfjqkyc --env-file .env.gm-test
```

CLI hedefinin gm-masasi-gemini-test olduğundan emin ol. API key veya dosya içeriğini Git'e commit etme. SUPABASE_URL ile SUPABASE_ANON_KEY/SUPABASE_PUBLISHABLE_KEY Edge Function ortamında Supabase tarafından sağlanır; bunları Gemini secret dosyasına ekleme.

GM_NARRATOR_TEST_USER_IDS yalnızca doğrulanmış, anonim olmayan test kullanıcısının Auth UUID'sini içermeli. GM_CONTEXT_ALLOWED_ORIGINS tam origin olmalı; path veya sonuna slash eklenmez.

## 6. Yalnızca gerekli iki Edge Function'ı deploy et

```bash
supabase functions deploy gm-context --remote=hpwgkkmxegevrtfjqkyc
supabase functions deploy gm-orchestrator --remote=hpwgkkmxegevrtfjqkyc
```

İki komutta da hedefin test projesi olduğunu doğrula. verify_jwt = true iki fonksiyon için de repo config'inde açık; bunu kapatma. Başka fonksiyonları toplu deploy etme.

Dağıtım sonrası doğrula:

```bash
supabase functions list --remote=hpwgkkmxegevrtfjqkyc
supabase migration list --remote=hpwgkkmxegevrtfjqkyc
supabase secrets list --remote=hpwgkkmxegevrtfjqkyc
```

Secrets list yalnızca secret adlarını göstermelidir; değerleri açığa çıkarma.

## 7. Gerçek Gemini + salt-okunur Gateway denemesi

PowerShell ortam değişkenlerini yalnızca kendi oturumunda ayarla:

- SUPABASE_URL: test projesinin Project URL'si
- SUPABASE_PUBLISHABLE_KEY: test projesinin publishable key'i
- GM_TEST_ACCESS_TOKEN: allowlist'teki anonim olmayan test kullanıcısının Supabase access JWT'si
- GM_TEST_ROOM_CODE: GME2E01
- GM_TEST_ROOM_KEY: seed scriptinin ürettiği test odası GM anahtarı

PowerShell çağrısı:

```powershell
$headers = @{
  Authorization = "Bearer $env:GM_TEST_ACCESS_TOKEN"
  apikey = $env:SUPABASE_PUBLISHABLE_KEY
}

$body = @{
  protocol = "GM_ORCHESTRATOR_V1"
  schema_version = 1
  room_code = $env:GM_TEST_ROOM_CODE
  gm_key = $env:GM_TEST_ROOM_KEY
  user_message = "Sentetik hikâye arşivinde 'bronze token canary caravan' ifadesini ara. search_story_archive aracının gerçek sonucuna dayanarak cevap ver; kayıt yoksa bunu açıkça belirt, bilgi uydurma. Deneme Kervancısı'nın sahnedeki durumunu da NPC context aracının döndürdüğü bilgilerle değerlendir."
  npc_ids = @()
  budget_chars = 8500
} | ConvertTo-Json -Depth 8

$result = Invoke-RestMethod `
  -Method Post `
  -Uri "$env:SUPABASE_URL/functions/v1/gm-orchestrator" `
  -Headers $headers `
  -ContentType "application/json" `
  -Body $body

$result | ConvertTo-Json -Depth 12
```

Başarılı gerçek denemede beklenenler:

- ok: true
- model: seçilen Gemini modeli
- provider_state: stateless
- Türkçe text
- tool_trace: hikâye arama aracı gerçekten çağrıldıysa search_story_archive için ok: true
- NPC aracı çağrıldıysa get_npc_context için başarılı trace
- usage: sağlayıcı token sayaçları (sağlanmadıysa alan bulunmayabilir)

Gerçek Gemini yanıtı provider çağrısını kanıtlar. Gerçek Gateway araç trace'i ve sentetik arşivdeki benzersiz ifadenin yanıta doğru yansıması, function-call → Gateway/RPC → function_result → final yanıt zincirini kanıtlar. Sadece HTTP 200 veya düz metin yanıtı tam başarı sayılmaz.

## 8. Sonucu paylaşırken

Sohbete yalnızca hassas değerleri çıkarılmış şu alanları getir:

- HTTP durum kodu
- ok
- model
- provider_state
- tool_trace
- usage
- hata varsa error.code

JWT, publishable key, Gemini API key, GM key, DB URL/parolası veya oda erişim bilgisini paylaşma.

Bu ilk kurulum yalnızca salt-okunur bağlam/arşiv/NPC araçlarını açar. Savaş, genel zar, büyü, envanter, para, karakter kaydı, harita ve GM_UPDATE_V4 yazımı devre dışıdır.
