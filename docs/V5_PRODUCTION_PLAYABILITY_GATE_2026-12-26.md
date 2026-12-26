# GM Masası V5 — Canlı Oynanabilirlik Kapısı
**Kontrol tarihi:** 2026-12-26  
**Canlı proje:** `bfngnzjgozrlpaavlhjk` · `eu-west-1` · PostgreSQL 17  
**Kod tabanı:** `main` · merge commit `19e4e694352985dba27f2cd3a6e320117f7faba8`

## Karar
**Canlı çok oyunculu oyun henüz başlatılmamalıdır.** V5 entegrasyonu ana dala alınmış ve izole kabul testlerinden geçmiştir; ancak üretim Supabase projesindeki Edge Function sürümleri yeni saldırı/HP/tur protokolünü taşımıyor ve son savaş-state migration'ları canlıya uygulanmamıştır.

Bu belge canlı şema veya Edge Function dağıtımı yapmaz. Üretim dağıtımı için ayrıca açık onay gerekir.

## Canlıda doğrulanan mevcut taban

Uygulanan migration listesinde şu V5 tabanı mevcut:
- V5 narrative Runtime key registry ve key bridge
- NE V2 atomic scene projection, V4 receipt-safe readback ve S-02 narrative Runtime bridge
- V5 CORE-01A encounter shell, public RPC bridge, active-encounter read ve read-only room scope
- S-02 GM initiative receipt read
- V5 active-scene NPC roster, NPC combat profiles/initiative receipts ve authoritative initiative commit
- V5 Runtime signing-key vault
- S-02 scene storage ve entity-validation fix

Canlıda bulunan Edge Function sürümleri:
| Edge Function | Canlı sürüm | Durum |
|---|---:|---|
| `gm-v5-runtime` | 6 | Yeni saldırı receipt ve tur devri komutları yok |
| `gm-v5-combat-owner` | 2 | Receipt→HP tüketimi ve turn-advance Owner eylemleri yok |
| `gm-orchestrator` | 3 | Yeni `SALDIRI_ISTEGI` marker yönergesi yok |
| `gm-context` | 3 | Bu savaş diliminin dağıtımına dahil değil |

## Canlıda eksik migration'lar

Aşağıdakiler canlı migration listesinde bulunmuyor:
1. `supabase/migrations/20261226190000_v5_private_owner_rls_hardening.sql`
2. `supabase/migrations/20261226200000_v5_authoritative_combat_state_v1.sql`
3. `supabase/migrations/20261226210000_s02_gm_weapon_attack_receipts_v1.sql`
4. `supabase/migrations/20261226220000_v5_apply_s02_weapon_attack_receipts_v1.sql`
5. `supabase/migrations/20261226230000_v5_turn_economy_and_advance_v1.sql`

Bu beş migration sırası değiştirilmeden, uygulamadan önce canlı şema bağımlılıkları yeniden doğrulanarak uygulanmalıdır. Özellikle `20261226210000` S-02 tablolarına; `20261226200000` encounter/initiative ve mevcut owner tablolarına; `20261226220000` hem S-02 receipt hem de PC/NPC combat-state owner'ına; `20261226230000` S-02 receipt ve combat owner'a dayanır.

## Canlı veri envanteri (salt okunur kontrol)

- Oda: 4
- Oyuncu karakter kaydı: 6
- V5 encounter toplamı: 0
- Aktif encounter: 0
- İnisiyatifi aktif encounter: 0

Bu nedenle ilk combat-state migration'ı öncesinde mevcut V5 encounter'larından state backfill gerekmiyor. Bununla birlikte dört mevcut oda ve altı oyuncu kaydı bulunduğundan migration ve Edge dağıtımı yine de canlı uyumluluk kontrolüyle yapılmalıdır; mevcut odaların V4/S-02 yazma yolları etkilenmemelidir.

## Dağıtım sırası

### 0. Ön koşul kontrolü
- `main` commit'i ve GitHub CI sonuçları sabitlenir.
- Canlı migration listesi, tablo/RPC imzaları ve Edge Function kaynak sürümleri yeniden okunur.
- Runtime signing-key vault kaydı ve Owner verification-key registry durumu doğrulanır.
- `gm-v5-runtime`, `gm-v5-combat-owner`, `gm-orchestrator` için kullanılacak kaynakların `main` ile byte/commit uyumu doğrulanır.

### 1. Veritabanı migration'ları
- Önce private Owner RLS hardening.
- Sonra authoritative PC/NPC combat state ve effect Owner.
- Sonra S-02 GM-marked weapon attack receipt.
- Sonra one-time S-02 receipt→Combat Owner→HP application.
- Son olarak turn economy ve GM turn advancement.
- Her migration sonrası beklenen tablo, function signature, grant ve RLS durumu kontrol edilir. Kısmi uygulama halinde sıradaki migration'a geçilmez.

### 2. Edge Function dağıtımı
- `gm-v5-combat-owner` yeni Owner action/capability ve SQL RPC tüketimini içerecek şekilde dağıtılır.
- `gm-v5-runtime` oyuncu `apply_attack_receipt` ve GM `advance_turn` komutlarını destekleyen uyumlu sürüme yükseltilir.
- `gm-orchestrator` doğrulanmış oyuncu/hedef/kuşanılmış silah için `SALDIRI_ISTEGI` marker sözleşmesini taşıyan sürüme yükseltilir.
- Dağıtım sonrası canlı Edge source version ve kısa smoke test sonucu kaydedilir.

### 3. Canlı tarayıcı kabulü
- Test odası ve en az iki ayrı gerçek oyuncu hesabı kullanılır.
- Davet bağlantısıyla katılım, karakter onayı, inisiyatif, GM tarafından NPC oluşturma ve birleşik sıra doğrulanır.
- Bir oyuncu ana silah saldırısı yapar; S-02 receipt, hedef HP, direnç/geçici can ve eylem tüketimi doğrulanır.
- Aynı saldırı isteğinin retry edilmesi HP'yi ikinci kez değiştirmemelidir.
- GM tur devri bir sonraki savaşçıyı ve yeni tur eylem bütçesini doğru göstermelidir.
- Yanlış oyuncu receipt'i, stale revision, ikinci saldırı eylemi ve farklı operation ile receipt tekrar kullanımı reddedilmelidir.

## Bu dağıtım kapsamı dışındaki kurallar

Bunlar tamamlanmış sayılmaz ve ilk canlı savaş kabulinde kapsam dışı tutulmalıdır:
- Fighter ve diğer sınıfların Extra Attack ilerlemeleri; Warlock Thirsting Blade
- Off-hand / çift silah bonus-action saldırısı
- Bonus action, reaction ve fırsat saldırısı eylem sahipliği
- Hareket, zor arazi ve Mekân Motoru konum değişimi
- Spell Owner üzerinden slot/pact slot/resource tüketimi ile HP/koşul commit'inin tek transaction olması

## Death Saves güvenlik kilidi

`death2014` migration'ı bu dağıtımda uygulanmamalıdır. Eski V4 GM HP yazma yolları, diğer legacy HP güncellemeleri ve V5 authoritative HP owner birlikte kapsanmadan Death Saves'i canlıda etkinleştirmek veri tutarsızlığı riski taşır. Önce tüm HP yazma yolları V5 HP guard ve owner protokolüne alınmalı, ardından ayrı bir migration/acceptance planı yapılmalıdır.

## Kabul kanıtı

- V5 temel combat + S-02 weapon receipt + one-time HP application + temel Attack Action/GM turn advancement: [CI #51975276932 — 64/64](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51975276932)
- Merge öncesi aynı dilimin tekrar kabulü ve PR kontrol paketi: [CI #51976220886 — V5 CORE-01A](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51976220886), [CI #51976220885 — Main CI](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51976220885), [CI #51976220842 — S-02 isolated SQL/local-auth](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51976220842), [CI #51976220826 — Spell Engine V1](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51976220826)
- Bu kabul testleri üretim dağıtımı veya gerçek tarayıcı/çok oyunculu kabulü değildir.
