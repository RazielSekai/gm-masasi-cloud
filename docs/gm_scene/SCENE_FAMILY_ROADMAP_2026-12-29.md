# GM Masası — Harita/Mekân Motoru Yol Haritası

**Tarih:** 29 Aralık 2026  
**Motor sürümü:** 1.4.0  
**Kapsam:** Yalnızca prosedürel sahne/mekân aileleri. Obje kütüphanesi aktarımı ayrı iş paketidir.

## Şu anki çekirdek: 15 mekân ailesi

| # | Mekân ailesi | Ayırt edici üretim öğeleri |
|---:|---|---|
| 1 | Orman | Açıklıklar, patikalar, ağaç kümeleri, çalılık ve kayalar |
| 2 | Mağara | Organik mağaralar, odalar, sarkıt/dikit, kristal ve su birikintileri |
| 3 | Han | Salon, mutfak, depo, bar, şömine, masa ve yatak/merdiven düzeni |
| 4 | Zindan | Oda-koridor ağı, kapılar, tuzaklar, sütunlar, sandık ve sunak |
| 5 | Köy / Kasaba | Evler, ahırlar, meydan, tarla, bahçe, kuyu ve yollar |
| 6 | Şehir Mahallesi | Yapı adaları, sokaklar, avlular, pasajlar, drenaj ve oturma alanları |
| 7 | Pazar / Çarşı | Dükkân, tezgâh, araba, kasa, çeşme ve geçiş koridorları |
| 8 | Tapınak | Nef, kutsal bölüm, sunak, sıralar, sütun, vitray ve mozaik |
| 9 | Demirci Atölyesi | Ocak, örs, körük, su teknesi, tezgâh, raf ve metal stoğu |
| 10 | Mezarlık | Mezarlar, türbeler, kript, heykel, kapı, duvar ve patika |
| 11 | Liman / Rıhtım | Su-kıyı hattı, iskele, gemi, ambar, balık pazarı ve vinç |
| 12 | Kale / Hisar | Savunma suru, burç, iç kale, kapı evi, hendek, köprü ve kuşatma alanı |
| 13 | Maden / Ocak | Galeri ağı, üretim odaları, ray, vagon, tahkimat, maden damarı ve kuyu |
| 14 | Kanalizasyon | Atık su kanalı, yürüme yolu, mazgal, boru, savak, merdiven ve bağlantı odası |
| 15 | Büyücü Kulesi | Dairesel kule planı, kütüphane, laboratuvar, çalışma odası, rün, portal ve döner merdiven |

Bu ailelerin her biri ayrı geometri üreticisi ve ayrı SVG çizicisi kullanır. Motorun 1.4.0 sürümüyle sahne JSON'u hâlâ şema v1'dir; yeni aileler yeni `type` ve kendilerine ait `geometry` anahtarlarıyla saklanır. Sunucu kaydı da bu dört yeni türü açıkça doğrular.

## D&D 5e maceralarına dayalı genişleme araştırması

İncelenen resmî D&D kaynakları, maceraların sadece zindan ve yerleşim haritalarıyla sınırlı olmadığını gösteriyor:

- **Storm King's Thunder:** Savage Frontier boyunca orman ve yerleşimlerin yanında Anauroch çölü, Reghed Buzulu, Sea of Moving Ice ve dev kaleleri gibi farklı çevre ve yapı tipleri bulunuyor. [D&D Beyond kaynak metni](https://www.dndbeyond.com/sources/dnd/skt) · [Wizards ürün özeti](https://wpn.wizards.com/en/products/storm-kings-thunder)
- **Forgotten Realms bölge rehberi:** Icewind Dale tundrası, Chult ormanları ve kayıp şehirleri, Underdark ve Calimshan çölleri ayrı keşif ortamları olarak sunuluyor. [D&D Beyond — The Forgotten Realms](https://www.dndbeyond.com/resources/2037-the-forgotten-realms)
- **Ghosts of Saltmarsh:** Kıyı yerleşimleri, gemiler, gemi enkazları ve sualtı mekânları deniz maceralarının önemli bir parçası. [D&D Beyond kaynak metni](https://www.dndbeyond.com/sources/dnd/gos) · [Macera/Maps özeti](https://www.dndbeyond.com/posts/1634-ghosts-of-saltmarsh-and-baldurs-gate-descent-into)
- **Curse of Strahd:** Köy ve kasaba yanında kale, malikâne, yel değirmeni ve kırsal/tekinsiz geçiş mekânları kullanılıyor. [D&D Beyond kaynak metni](https://www.dndbeyond.com/sources/dnd/cos)
- **Dungeon of the Mad Mage:** Klasik zindan içinde bile farklı kat ve temalar var; arcane odalar, bataklık katı, yeraltı ormanı ve yeraltı sığınağı tek bir "zindan" görseline indirgenemiyor. [D&D Beyond kaynak metni](https://www.dndbeyond.com/sources/dnd/wdotmm)

Bu örnekler, her isim için yeni bir üretici yazmamız gerektiği anlamına gelmiyor. Aynı top-down plan türü; biyom, zemin, ışık, prop grubu ve encounter öğeleriyle varyantlaştırılabilir. Yeni aileyi ancak yol, oda, savunma, yükseklik veya su düzeni gibi mekânsal yapı gerçekten değişiyorsa ayırmak daha doğru.

## Önerilen sonraki aileler

### Öncelik 1 — Yeni ayrı üreticiler

| Sıra | Aday | Neden gerekli | Önerilen temel geometri |
|---:|---|---|---|
| 1 | Bataklık / Sazlık | Kıyı ve ormandan farklı geçiş, görüş ve zemin yapısı | Adaçıklar, bataklık havuzları, sazlık, batık patika, tahta geçit |
| 2 | Çöl / Vaha / Kanyon | Anauroch ve Calimshan benzeri uzun yolculuk/çöl maceraları | Kum sırtı, kayalık, kanyon geçidi, vaha, kuyu, kervan kampı |
| 3 | Kar / Buzul / Tundra | Icewind Dale ve Reghed Buzulu gibi soğuk çevreler | Buz yarığı, kar seti, donmuş göl, mağara ağzı, kamp ve sığınak |
| 4 | Harabe / Kayıp Şehir | Tapınak ve zindan tek başına antik yerleşim dokusunu karşılamıyor | Yıkık yapı adaları, sütunlu cadde, çökmüş meydan, istilacı bitki örtüsü |
| 5 | Gemi / Gemi Güvertesi ve İç Mekân | Liman, geminin kendisi değildir; gemi çatışması ve boarding sık görülür | Güverte, direk/yelken, kamaralar, ambar, top güvertesi ve borda |
| 6 | Malikâne / Saray | Sosyal entrika, keşif ve baskın için ayrı iç plan gerekir | Avlu, salon, merdiven, özel daire, balo/ziyafet salonu, hizmet koridoru |

### Öncelik 2 — Özel kampanya ihtiyaçları

| Aday | Ayrı üretici mi, varyant mı? | Gerekçe |
|---|---|---|
| Sualtı Harabesi / Batık | Başlangıçta Liman/Maden/Harabe üstüne sualtı varyantı; sonra ayrılaştırılabilir | Ghosts of Saltmarsh sualtı mekânlarını ve batıkları açıkça kullanıyor |
| Yeraltı Şehri | Ayrı üretici | Maden ve kanalizasyondan farklı olarak yoğun yapı adaları, meydan, köprü ve katmanlı sokaklar gerekiyor |
| Elemental / Dış Düzlem | Şimdilik tema/biom varyantı | Düzlemler arası görsel farklılık çoğu zaman yeni mekânsal plan gerektirmiyor |
| Savaş Alanı / Kuşatma Kampı | Kale ve açık alan üstüne senaryo varyantı | Mevcut alanların üstüne hendek, kamp, siper ve kuşatma makinesi eklenebilir |

## Önerilen kapsam kararı

15 aile, temel bir macera için yeterli çekirdeği oluşturuyor. Genel amaçlı bir kampanya motoru için sonraki ayrı üretici hedefini **21 aileye** çıkarmayı öneriyorum: yukarıdaki Öncelik 1 listesindeki altı aile.

Sualtı harabesi ve yeraltı şehri ise sonraki dalganın ilk iki adayı olsun. Böylece sırf her biyom veya renk paleti için ayrı algoritma yazmak yerine gerçek mekânsal ihtiyaçlara göre büyürüz.

## Test / entegrasyon kapısı

Her yeni aile için:
1. Aynı seed ile geometri ve SVG deterministik olmalı.
2. Farklı seed'ler anlamlı farklılık üretmeli.
3. Her tipin zorunlu geometri anahtarları, sonlu koordinatları ve JSON round-trip'i test edilmeli.
4. SVG çizimi sahne verisini değiştirmemeli.
5. S-02 kayıt/okuma RPC'si yeni türü kabul etmeli.
6. Canonical standalone HTML, ana motorla bayt düzeyinde aynı motor kodunu taşımalı.
