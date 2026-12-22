# Savaş motoru: inceleme ve ilk geliştirme adımı

İncelenen: A16.15 (güncel canlı sürüm olduğu varsayıldı). Salt okunur, hedefli tarama; tam denetim değil. Satır numaraları HTML'deki 3. `<script>` bloğuna göredir.

## Gerçek mimari
Kurallar istemciye ve dış GM'e dağılmış: oyuncu istemcisi (silah saldırısı, tur ekonomisi, büyü zar planı) → `dnd_submit_action` → dış GM → GM_UPDATE_V3 → `validateGMCombatState` → `dnd_apply_gm_update_v3`. Silah saldırısının kayda kadar olan son halkaları sonuna kadar izlenmedi.

## Kusurlar (kanıt)
1. **Oyuncu düşmanın savunmasını yazıyor:** `performInventoryWeaponAttack` (3796+) hedef adını ve Zırh Sınıfı'nı `window.prompt` ile oyuncudan alıyor. En kritik kusur.
2. **Düşmanın mekanik durumu yok:** `memory.combat.order` (1582, 6147) kimlik ve inisiyatif tutuyor; Can/AC/konum/saldırı yok.
3. **İnisiyatif zarı GM yükünden geliyor** (6143–6146); yalnızca toplamın tutarlılığı denetleniyor.
4. **Tur ekonomisi istemcide** (1602–1650), sunucuda zorlanmıyor.
5. `deathSave` adlı bir yapı bulunamadı (ada dayalı tarama).

## A16.16
Kullanılabilir: hasar/direnç hesabı (yeni çözümleyici bunu kullanıyor), durum/süre, idempotency. Yetersiz: saldırı zarı, inisiyatif, eylem ekonomisi, ölüm kurtarması, taktik yok. **Uygulamaya bağlı değil**, SQL'i dağıtılamaz. Not: A16.16 testleri 330776'yı bellek içi örnek oda kodu olarak kullanıyor; canlıya bağlantı olmadı, ama değiştirilmeli.

## Hedef mimari ve plan
İstemci yalnızca niyet gönderir → sunucu yetki + sıra denetler → sunucuda zar → `act()` → durum ve günlük tek transaction'da → anlatı motoru yalnızca günlüğü anlatır.
Sıra: (1) bu çekirdek, (2) sunucu tarafı (Edge Function; gerçek SQL şeması gerekli), (3) oyuncu/GM ekranı, (4) büyüler ve sınıf özellikleri.
Risk: çekirdek istemcide çalıştırılırsa yetki denetimi anlamsızdır.

## Kabul koşulları
| # | Koşul | Durum |
|--|--|--|
|1|İnisiyatif/tur sırası|Kısmen: tutarlı; oyuncu kendi inisiyatifini henüz atmıyor|
|2|Sahiplik ve eylem hakkı|Kısmen: eylem, hareket, sıra testli; bonus eylem/tepki kullanılmıyor|
|3|Saldırı/hasar/kurtarma|Kısmen: saldırı, kritik, direnç, ölüm ve konsantrasyon kurtarması|
|4|Büyü ve durumlar|**Karşılanmadı**: büyü yok; yalnızca birkaç durumun saldırıya etkisi|
|5|Taktik|Asgari: hedef seçimi, yaklaşma, kaçınma. Geri çekilme yok|
|6|Geçersiz/tekrar eylem|Çekirdekte karşılandı|
|7|Kalıcılık|**Karşılanmadı**|
|8|Ekranlar|**Karşılanmadı**: yalnızca Türkçe kural günlüğü|
|9|Çok turlu uçtan uca|Çekirdek düzeyinde: 200 tohumlu savaş bitiyor; uygulama/DB yok|

Ayrıca eksik: fırsat saldırısı, zor arazi/yol bulma, ayağa kalkma, iyileştirme eylemi, sınıf kaynakları, sürpriz.

## Entegrasyon (henüz yapılmadı)
`startCombat(savaşçılar, roll)`, `act(durum, niyet, kimlik, roll)`, `chooseNpcAction(durum, eylemKimliği)` sunucuda çağrılmalı; `roll` ve `kimlik` istemciden alınmamalı. Test: `node --test`. Git dalı açılmadı (depo erişimi yok); ayrı klasör olarak teslim.
