# Ayşecik — BATCH 008 / İlk Seviye Büyüler (25 kayıt)

**Kurallar:** D&D 5e 2014. 2024/5.5e ve Unearthed Arcana kesinlikle yok.
**Kanonik şema:** `SPELLS/schema/spell.schema.1.2.0.json` — değiştirilmeyecek.
**Hedef dosya:** `SPELLS/batches/batch-008-level-1.json`
**Kayıt:** 25 büyü.

## Kaynak sınırı
- Player's Handbook (2014)
- Xanathar's Guide to Everything (2017)

## Paketteki büyüler
1. `absorb_elements` — Absorb Elements / Elementleri Em (PHB/XGE p.150; direct lists: Druid, Ranger, Sorcerer, Wizard; audited feature candidates: 8)
  - SOURCE CONFLICT: inventory Xanathar's Guide to Everything (2017) p.150; publisher Legacy attribution Elemental Evil Player's Companion (2015) p.150. Keep unresolved / needs_review unless primary printed source is checked.
2. `alarm` — Alarm / Türkçe ad yok (PHB/XGE p.211; direct lists: Ranger, Wizard; audited feature candidates: 9)
3. `animal_friendship` — Animal Friendship / Hayvan Dostluğu (PHB/XGE p.212; direct lists: Bard, Druid, Ranger; audited feature candidates: 5)
4. `armor_of_agathys` — Armor of Agathys / Agathys'in Zırhı (PHB/XGE p.215; direct lists: Warlock; audited feature candidates: 4)
5. `arms_of_hadar` — Arms of Hadar / Hadar'ın Kolları (PHB/XGE p.215; direct lists: Warlock; audited feature candidates: 3)
6. `bane` — Bane / Felaket (PHB/XGE p.216; direct lists: Bard, Cleric; audited feature candidates: 8)
7. `beast_bond` — Beast Bond / Hayvan Bağı (PHB/XGE p.150; direct lists: Druid, Ranger; audited feature candidates: 4)
  - SOURCE CONFLICT: inventory Xanathar's Guide to Everything (2017) p.150; publisher Legacy attribution Elemental Evil Player's Companion (2015) p.150. Keep unresolved / needs_review unless primary printed source is checked.
8. `bless` — Bless / Kutsama (PHB/XGE p.219; direct lists: Cleric, Paladin; audited feature candidates: 7)
9. `burning_hands` — Burning Hands / Yanan Eller (PHB/XGE p.220; direct lists: Sorcerer, Wizard; audited feature candidates: 10)
10. `catapult` — Catapult / Mancınık (PHB/XGE p.150; direct lists: Sorcerer, Wizard; audited feature candidates: 8)
  - SOURCE CONFLICT: inventory Xanathar's Guide to Everything (2017) p.150; publisher Legacy attribution Elemental Evil Player's Companion (2015) p.150. Keep unresolved / needs_review unless primary printed source is checked.
11. `cause_fear` — Cause Fear / Korku Sal (PHB/XGE p.151; direct lists: Warlock, Wizard; audited feature candidates: 7)
12. `ceremony` — Ceremony / Seremoni (PHB/XGE p.151; direct lists: Cleric, Paladin; audited feature candidates: 6)
13. `chaos_bolt` — Chaos Bolt / Kaos Oku (PHB/XGE p.151; direct lists: Sorcerer; audited feature candidates: 4)
14. `charm_person` — Charm Person / Kişi Cezbet (PHB/XGE p.221; direct lists: Bard, Druid, Sorcerer, Warlock, Wizard; audited feature candidates: 9)
15. `chromatic_orb` — Chromatic Orb / Kromatik Küre (PHB/XGE p.221; direct lists: Sorcerer, Wizard; audited feature candidates: 7)
16. `color_spray` — Color Spray / Renk Spreyi (PHB/XGE p.222; direct lists: Sorcerer, Wizard; audited feature candidates: 8)
17. `command` — Command / Emret (PHB/XGE p.223; direct lists: Cleric, Paladin; audited feature candidates: 9)
18. `compelled_duel` — Compelled Duel / Mecburi Düello (PHB/XGE p.224; direct lists: Paladin; audited feature candidates: 4)
19. `comprehend_languages` — Comprehend Languages / Dilleri Anla (PHB/XGE p.224; direct lists: Bard, Sorcerer, Warlock, Wizard; audited feature candidates: 10)
20. `create_or_destroy_water` — Create or Destroy Water / Su Yarat ya da Yoket (PHB/XGE p.229; direct lists: Cleric, Druid; audited feature candidates: 4)
21. `cure_wounds` — Cure Wounds / Yaraları İyileştir (PHB/XGE p.230; direct lists: Bard, Cleric, Druid, Paladin, Ranger; audited feature candidates: 8)
22. `detect_good_and_evil` — Detect Good and Evil / İyi ve Kötüyü Hisset (PHB/XGE p.231; direct lists: Cleric, Paladin; audited feature candidates: 5)
23. `detect_magic` — Detect Magic / Büyüyü Hisset (PHB/XGE p.231; direct lists: Bard, Cleric, Druid, Paladin, Ranger, Sorcerer, Wizard; audited feature candidates: 14)
24. `detect_poison_and_disease` — Detect Poison and Disease / Zehir ve Hastalığı Hisset (PHB/XGE p.231; direct lists: Cleric, Druid, Paladin, Ranger; audited feature candidates: 7)
25. `disguise_self` — Disguise Self / Kılık Değiştir (PHB/XGE p.233; direct lists: Bard, Sorcerer, Wizard; audited feature candidates: 12)

## Üretim görevi

Bu 25 büyünün tamamını şema 1.2.0'a uygun kanonik JSON kaydı olarak üret. Sadece denetim raporu yazma; teslimatın ana ürünü tam `spells[]` kayıtları olsun.

### A. Kurallar ve kaynaklar
1. Mekanikleri birincil 2014 kural metnine göre yaz. Kanguen 5eTürkçe 1.44.0 Türkçe ad ve çeviri referansıdır; tek başına mekanik doğrulama kaynağı değildir.
2. Her kayıt tam 20 üst seviye alana sahip olmalı. Ek alan ekleme, şemayı değiştirme.
3. PHB/XGE büyü metinlerini, menzil, hedef, süre, bileşen, konsantrasyon, ritüel, hasar, kurtulma zarı, etkiler, seviye ölçeklemesi ve yüksek seviyede kullanım ayrıntılarını eksiksiz işle.
4. Kaynak kitabı/sayfa envanterle uyumlu olsun. Kaynak belirsizliği varsa bunu `sources`, `status` ve `notes` içinde açıkça işaretle; tahminle doğrulanmış yapma.
5. Her alan için tam 20 anahtarlı `field_status_map` ekle. `inferred` veya `unknown` alan varsa kaydı `verified` işaretleme; uygun şekilde `needs_review` ya da `unresolved` kullan.

### B. Erişim alanı — önemli sınır
1. `access[]` içinde envanterdeki doğrudan sınıf listelerini aynen koru. Sınıf listeleri ile alt sınıf/yetenek/ırk erişimini birbirine karıştırma.
2. Bu iş paketindeki kapsam, mevcut 1.2.0 kayıt sözleşmesi açısından doğrudan sınıf-listesi erişimidir. Feature-derived route adaylarının genişletilmiş muhasebe bilgisi `research/level-01-access-audit` dalındaki 72 büyülük matriste yer alır.
3. `SPELLS/access-features.json` şu anda cantrip kapsamlıdır. Kayıt içinde mevcut registry'de bulunmayan `feature_id` uydurma veya kaynağı olmayan alt sınıf erişimi ekleme.
4. Bu nedenle 1.2.0 `access[]` içine doğrulanmamış feature route gömmek yerine, ilgili erişim adaylarını `notes` içinde matris referansıyla belirt. Matrisin kendisini değiştirme.
5. Bu ayrım, mekanik kanonikleştirmeyi durdurmak için gerekçe değildir. Yalnızca feature-access entegrasyonu ayrı iş kalır.

### C. Üç kaynak çatışması
`absorb_elements`, `beast_bond` ve `catapult` için Kanguen envanter locatory PHB/XGE envanter kaydı içinde XGE gösterirken yayınevi D&D Beyond Legacy compendium attribution EEPC gösteriyor. Bu çelişki basılı kaynak spot-check'i gerektiriyor.
- Mevcut envanter birincil kaynağını sessizce değiştirme.
- Legacy attribution'ı ayrı bir `rules_clarification` kaydı veya açık `source_conflict` notuyla belirt.
- Bu üç kaydı teyit edilene kadar `needs_review` yap; bunlar yüzünden diğer 22 büyünün üretimini durdurma.

### D. Etkiler ve otomasyon
1. Her mekanik etkiyi ayrı, anlamlı `effects[]` girdilerine ayır.
2. Her effect için karşılık gelen tek `automation[]` girdisi ve aynı `effect_id` olmalı.
3. Otomasyonun deterministik olmadığı yerlerde `manual_steps` kullan; otomasyonu olduğundan fazla iddia etme.
4. Hasar formüllerinde zar ifadesini ve sabit/özellik modifiyerini ayrı typed alanlarda tut. Etki zamanlamasını tetikleyiciye bağla.
5. Alan geometrisi, menzil, hedef sayısı, çoklu seçim, konsantrasyon ve büyü slotuyla yükseltme gibi mekanik ayrıntıları düz metin içinde kaybetme.

### E. Teslimat
- `SPELLS/batches/batch-008-level-1.json` dosyasını oluştur.
- `batch_id = batch_008_level_1`, `schema_version = 1.2.0`, `record_count = 25` kullan.
- JSON dışında ayrı bir kısa raporda yalnızca REVIEW/BLOCKED gerektiren kayıtları, eksik kaynakları ve açık soruları bildir.
- İş bitince şema doğrulayıcısı ve semantic testleri çalıştırılabilecek şekilde JSON'u temiz ve parse edilebilir bırak.
- Önce tüm 25 kaydı üret; bir belirsizlik tek bir büyüye aitse yalnızca o kaydı incelemeye ayır, bütün partiyi durdurma.

**Öncelik:** Tamamlanmış kanonik büyü kayıtları. Yeni şema tasarımı veya genel araştırma raporu bu teslimatın yerine geçmez.
