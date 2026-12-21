# GM Masası A16.16 — Ortak Savaşçı / Hedef Motoru

Saf mekanik çekirdek + A16.15 adapter'ı + önerilen (dağıtılmamış) Supabase taslağı + otomatik testler. Bağımlılıksız (Node ≥ 18; SQL aracı için Python 3).

> **ÖNCE OKUYUN:** SQL **dağıtılamaz** durumdadır (`PROPOSED / NOT DEPLOYABLE UNTIL DB CONTRACT VERIFIED`). Gerçek DB sözleşmesi doğrulanamadığı için oda/üye/GM çözümleme fonksiyonları her çağrıda hata veren yer tutuculardır ve dosyanın ilk komutu bilerek hata verir. Canlı Supabase'e **hiçbir şey yazılmadı**, A16.15 HTML **değiştirilmedi**.

## Ne var, ne doğrulandı?

| Bileşen | Durum |
|---------|-------|
| `src/combatant-engine.v1.js` — saf çekirdek (ağ/DOM/saat/rastgelelik yok) | ✅ 103 testle doğrulandı |
| `src/combatant-a16-adapter.v1.js` — A16.15 köprüsü (RPC enjekte) | ✅ bellek içi RPC modeline karşı doğrulandı |
| `schemas/` (revize, geriye uyumlu) + `schemas/original/` | ✅ alt küme doğrulayıcı + 9.000 mutasyonlu fuzz · ⚠️ resmi ajv-2020 **çalıştırılamadı** |
| `supabase/proposed/` — migration, rollback, scratch doğrulama betiği | ⛔ **Dağıtılamaz.** Statik inceleme geçti; **gerçek Postgres'te çalıştırılmadı** |
| Gerçek Supabase / tarayıcı | ⛔ yapılmadı |

Ayrıntılar: `docs/A16_16_TEKNIK_DEVIR_RAPORU.md` (15 bölüm).

## Hızlı başlangıç

```bash
npm test                 # 103 otomatik test (node --test)
npm run check:syntax     # node --check + py_compile
npm run review:sql       # SQL statik inceleme (Postgres ayrıştırması DEĞİL)
npm run demo             # uçtan uca demo (bellek içi RPC; Supabase'e bağlanmaz)
npm run verify:all       # hepsini sırayla çalıştırır
npm run test:schema:ajv  # opsiyonel: resmi ajv-2020 (önce: npm i ajv)
```

## Dizin yapısı

```
src/        motor + adapter (UMD: window.GMCombatantEngineV1 / window.GMCombatantA16AdapterV1)
schemas/    combatant.v1 / combatant-event.v1 (revize) · original/ (teslim alınan, aynen)
examples/   örnek kayıt/olaylar · integration/demo-node.js
fixtures/   A16.15'ten üretilmiş 561 altın hasar vektörü
reference/  A16.15 fonksiyonlarının BİREBİR alıntıları + SHA-256 manifest (yalnızca test için)
supabase/proposed/   PROPOSED migration · rollback · verify (scratch DB için)
tests/      kabul matrisi (#01–#50), parite, şema, SQL araç mutasyonları, regresyon
tools/      SQL statik inceleme, sözdizimi denetimi, altın vektör üretici
test-output/  GERÇEK test çıktıları (spec raporu, SQL inceleme, demo, ortam, atlanan ajv)
docs/       devir raporu · entegrasyon rehberi · şema revizyonları · DB doğrulama listesi · güvenlik/migrasyon/rollback · kabul matrisi
```

## Okuma sırası

1. `docs/A16_16_TEKNIK_DEVIR_RAPORU.md` — durum, bulgular, riskler, beklentiler.
2. `docs/DB_SOZLESMESI_DOGRULAMA_LISTESI.md` — SQL'i dağıtılabilir yapmak için kapatılacak 5 madde.
3. `docs/ENTEGRASYON_REHBERI.md` — A16.15'e bağlama adımları ve API başvurusu.
4. `docs/KABUL_MATRISI_50_MADDE.md` — 50 maddenin gerçek test sonuçları.

## Değişmez ilkeler

`gm_memory.combat` tek initiative/turn otoritesidir; oyuncu karakterleri `dnd_players.character` akışında kalır; savaşçılar yalnızca `npc:<slug>`; hedef adı kimlik değildir; her mekanik değişiklik kararlı `eventId` ister; test edilmemiş kapsam başarılı gösterilmez.
