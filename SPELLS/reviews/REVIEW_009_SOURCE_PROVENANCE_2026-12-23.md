# REVIEW-009 — 2014 kaynak provenansı ve Türkçe ad incelemesi

**Tarih:** 2026-12-23  
**Kapsam:** D&D 5e 2014; 2024/UA hariç  
**Batch:** `SPELLS/batches/batch-009-level-1.json`  
**İnceleme kimliği:** `REVIEW-009-SOURCE-PROVENANCE`

## Karar özeti

| Kayıt | Araştırma sonucu | Doğru yayın zinciri | Mevcut Batch 009 kaydı |
|---|---|---|---|
| `earth_tremor` | Provenans çelişkisi araştırmayla çözüldü | EEPC, Mart 2015, basılı s.17; XGE, 2017, s.155 yeniden basım | Bu görevde değiştirilmedi; mevcut REVIEW korunuyor |
| `ice_knife` | Provenans çelişkisi araştırmayla çözüldü | EEPC, Mart 2015, basılı s.19; XGE, 2017, s.157 yeniden basım | Bu görevde değiştirilmedi; mevcut REVIEW korunuyor |
| `hex` | 2014 için doğrulanmış yayımlanmış Türkçe ad bulunamadı | PHB 2014, s.251; Kanguen 1.44.0 adı boş | `name_tr: "Hex"`, alan durumu `unknown`, REVIEW korunmalı |

**Dosya değişikliği sınırı:** Kullanıcının “var olan batch kayıtlarını değiştirme” talimatı gereği Batch 009 JSON'u, Batch 009 doğrulayıcısı ve önceki kayıtlar bu araştırma sırasında değiştirilmedi. Earth Tremor ve Ice Knife için kaynak provenansı araştırma düzeyinde çözüldü; kanonik alanların güncellenmesi ayrı, açıkça yetkilendirilmiş bir veri düzeltmesi gerektirir.

## 1. Earth Tremor

### Birincil ilk yayın

- **Kitap:** *Elemental Evil Player's Companion* (Wizards of the Coast)
- **Yayın tarihi:** Mart 2015
- **Basılı sayfa:** 17
- **PDF kanıtı:** Yayıncı PDF'sinin künye satırında “Published March 2015” ve ©2015 ibaresi bulunur. Aynı PDF'de büyü “Earth Tremor”, 1st-level evocation olarak yer alır; basılı sayfa numarası 17, Earth Tremor metninin hemen ardından gelen sayfa altlığında görünür.
- **Birincil PDF:** https://media.wizards.com/2016/downloads/DND/EE-Players-Companion.pdf

### XGE yeniden basımı

- **Kitap:** *Xanathar's Guide to Everything*
- **Yayın yılı:** 2017. D&D Beyond dijital kitap kaydı 10 Kasım 2017'yi; yayıncı ürününü dağıtan Asmodee kataloğu basılı ürün yayın tarihini 21 Kasım 2017 olarak verir.
- **Basılı sayfa:** 155
- **XGE sayfa çapraz kontrolü:** https://5e.tools/spells/earth-tremor-xge.html
- **XGE yayın tarihi:** https://www.dndbeyond.com/sources/dnd/xgte
- **Basılı dağıtım tarihi:** https://www.asmodee.co.uk/products/wtcc22090000-xanathars-guide-to-everything-dungeons-dragons-ddn

### Metin farkı / yeniden basım izi

EEPC p.17, menzili “Self (10-foot radius)” ve zemindeki sarsıntıyı “10-foot radius” olarak ifade eder. XGE p.155 metni menzili 10 feet olarak verir ve “within range” dilini kullanır. XGE metninde ayrıca yumuşak toprak/taşın elle temizlenmesi için her 5-foot-diameter bölüm başına en az 1 dakika gerektiği açıkça eklenmiştir. Hasar (1d6 bludgeoning), Dexterity kurtarması, başarısızlıkta prone, uygun zeminde difficult terrain ve slot seviyesi başına +1d6 hasar omurgası aynıdır.

Bu nedenle XGE, 2015'te ilk yayımlanan büyünün 2017 tarihli yeniden basımı/güncellenmiş metin tanığıdır; ilk yayın kaynağı değildir.

## 2. Ice Knife

### Birincil ilk yayın

- **Kitap:** *Elemental Evil Player's Companion* (Wizards of the Coast)
- **Yayın tarihi:** Mart 2015
- **Basılı sayfa:** 19
- **PDF kanıtı:** Aynı yayıncı PDF'si “Published March 2015” ve ©2015 ibarelerini taşır. “Ice Knife”, 1st-level conjuration başlığıyla yer alır. Büyü açıklaması, sayfa 18 altlığından sonra başlar ve sayfa 19 altlığından önce tamamlanır; basılı kitap sayfası 19'dur.
- **Birincil PDF:** https://media.wizards.com/2016/downloads/DND/EE-Players-Companion.pdf

### XGE yeniden basımı

- **Kitap:** *Xanathar's Guide to Everything*
- **Yayın yılı:** 2017 (dijital yayın 10 Kasım; basılı dağıtım 21 Kasım 2017)
- **Basılı sayfa:** 157
- **XGE sayfa çapraz kontrolü:** https://5e.tools/spells/ice-knife-xge.html
- **Yayın tarihleri:** Yukarıdaki D&D Beyond ve Asmodee kayıtları.

### Metin farkı / yeniden basım izi

EEPC p.19 ve XGE p.157 metinleri, menzildeki tek hedefe ranged spell attack, isabette 1d10 piercing, isabet/ıskalama fark etmeksizin patlama ve 2d6 cold için Dexterity kurtarması ile yüksek yuva başına +1d6 cold artışını korur. Patlama alanı ifadesinde küçük bir metin farkı vardır: EEPC, 5 fit mesafeyi “buzun patladığı nokta”na göre tanımlar; XGE metni “it” zamiriyle ifade eder. Kaynak metinlerinin bu farkı, hedef/etki merkezinin oyun alanında nasıl belirlendiği konusunda ayrı bir yorum notu olarak korunmalıdır; menzil/hasar temelini değiştirmez.

## 3. D&D Beyond sayfa-atıf çelişkisinin nedeni

D&D Beyond forumundaki 15 Temmuz 2018 tarihli başlık, EEPC'den XGE'ye yeniden basılan büyülerin kaynak kitabı etiketinin EEPC kalabildiğini, buna karşılık görüntülenen sayfa numarasının XGE sayfa numarası olduğunu açıkça belgeliyor. D&D Beyond kurucu/ekip yanıtı, veri modelinin tek bir kaynak kitabı belirtebildiğini ve daha sonra yeniden basım olasılığının tasarım sırasında hesaba katılmadığını söylüyor.

- Forum başlığı ve yanıt: https://www.dndbeyond.com/forums/d-d-beyond-general/bugs-support/20755-spells-from-eepg-reprinted-in-xgte-have-wrong-page
- İlgili başlıkta Earth Tremor ve Ice Knife açıkça yeniden basılan büyüler listesinde yer alır.
- Bu bulgu, Legacy spell-profile kaydındaki “EEPC p.155 / p.157” biçiminin **basılı EEPC sayfası olmadığını** açıklar. EEPC'nin gerçek basılı sayfaları 17 ve 19'dur; 155 ve 157, XGE'deki sayfa konumlarıdır.

## 4. Hex — Türkçe ad denetimi

- **Birincil metin:** *Player's Handbook* (2014), s.251.
- **Kanguen:** 5eTürkçe 1.44.0 envanter kaydında `name_tr: null`; `Hex` için yayımlanmış, doğrulanmış 2014 Türkçe başlık bulunmuyor.
- **Bulunan aday:** rpg.com.tr, “Nazar (Hex)” başlığını gösteriyor; fakat sayfa kendi durumunu açıkça “Taslak çeviri” olarak işaretliyor ve kaynağını “SRD 5.2 · Wizards of the Coast” olarak tanımlıyor. Bu, 2014 PHB için doğrulanmış yayımlanmış çeviri kanıtı değildir.
- **Aday bağlantı (kabul edilmedi):** https://rpg.com.tr/srd/buyuler/nazar/
- **Karar:** “Nazar” Batch 009'a aktarılmamalı. 2024/SRD 5.2 terminolojisi ve taslak çeviri, 2014 PHB kaydındaki eksik alanı doğrulamıyor. Şema 1.2.0 null kabul etmediği için mevcut `name_tr: "Hex"` görüntüleme fallback'i kalmalı; `field_status_map.name_tr = "unknown"` ve overall status `needs_review` korunmalı.

## 5. Kaynak kararları ve devam notu

1. `earth_tremor` için önerilen kaynak provenansı: primary rule = EEPC (2015), p.17; rules clarification / reprint witness = XGE (2017), p.155. XGE'nin 2017 wording farkları (10-ft range ve el ile temizleme süresi) kaynak notunda korunmalı.
2. `ice_knife` için önerilen kaynak provenansı: primary rule = EEPC (2015), p.19; rules clarification / reprint witness = XGE (2017), p.157. Patlama merkezi metin farkı kaynak notunda korunmalı.
3. `hex` için doğrulanmış 2014 Türkçe ad bulunamadı; mevcut unknown kararı doğrudur.
4. Batch 009 içeriği bu görev sınırı gereği değiştirilmedi. Bu rapor tek başına mevcut JSON'daki REVIEW bayraklarını otomatik olarak kapatmaz.

## Kaynak listesi

- Wizards of the Coast, *Elemental Evil Player's Companion* (March 2015), PDF, basılı ss.17 ve 19: https://media.wizards.com/2016/downloads/DND/EE-Players-Companion.pdf
- D&D Beyond, *Xanathar's Guide to Everything* source entry (10 Nov 2017): https://www.dndbeyond.com/sources/dnd/xgte
- Asmodee UK, XGE publisher product listing (21 Nov 2017): https://www.asmodee.co.uk/products/wtcc22090000-xanathars-guide-to-everything-dungeons-dragons-ddn
- 5e.tools, Earth Tremor XGE p.155 / EEPC p.17 cross-index: https://5e.tools/spells/earth-tremor-xge.html
- 5e.tools, Ice Knife XGE p.157 / EEPC p.19 cross-index: https://5e.tools/spells/ice-knife-xge.html
- D&D Beyond forum, 15 Jul 2018 source attribution discussion: https://www.dndbeyond.com/forums/d-d-beyond-general/bugs-support/20755-spells-from-eepg-reprinted-in-xgte-have-wrong-page
- rpg.com.tr “Nazar (Hex)” draft SRD 5.2 translation, explicitly not accepted: https://rpg.com.tr/srd/buyuler/nazar/
