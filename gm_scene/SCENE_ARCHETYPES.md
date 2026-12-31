# GM Masası – Prosedürel Sahne Türleri

Üretici sürümü: 1.5.0  
Sahne JSON şeması: 1 (geriye dönük uyumlu)

## Sahne aileleri

Her tür kendi deterministik geometri üreticisine ve SVG çizicisine sahiptir. Aynı tür ve seed aynı geometriyi ve SVG'yi üretir. Yeni türler var olan JSON şemasında tür-özel geometri alanları kullanır; şema sürümünü yükseltmez.

| Tür | Kullanım | Üretilen içerik |
|---|---|---|
| Orman | Açık alan, pusu ve keşif | Ağaç kümeleri, açıklıklar, patika, çalı, kaya ve bitkiler |
| Mağara | Doğal yeraltı | Doğal odalar, geçitler, kristaller, sarkıtlar ve su birikintileri |
| Han | İç mekân | Salon, mutfak, depo, tezgâh, şömine, masa ve merdiven |
| Zindan | Yapay yeraltı | Odalar, koridorlar, kapılar, sütunlar, tuzaklar ve sandıklar |
| Köy / Kasaba | Küçük yerleşim | Evler, ahırlar, tarlalar, bahçeler, kuyu, yollar ve çitler |
| Şehir Mahallesi | Kentsel doku | Sokaklar, yapı adaları, dükkânlar, atölyeler, avlular ve revaklar |
| Pazar / Çarşı | Kamusal ticaret | Dükkânlar, tezgâhlar, el arabaları, çeşme, sandık ve sancaklar |
| Tapınak | Dinsel iç mekân | Nef, kutsal alan, sunak, oturma sıraları, sütunlar, vitray, mozaik ve mumlar |
| Demirci Atölyesi | Üretim iç mekânı | Ocak, örs, iş tezgâhı, körük, su teknesi, alet ve metal rafları |
| Mezarlık | Açık alan ve keşif | Duvar, kapı, mezar taşları, türbe, mahzen girişi, heykel, ağaç ve fener |
| Liman / Rıhtım | Kıyı ve ticaret | Su alanı, rıhtım, iskele, gemiler, depo, balık pazarı, vinç ve yük |

## Tasarım sınırları

- Üreticiler seed tabanlıdır; Math.random kullanılmaz.
- Geometri, SVG çiziminden bağımsız saklanır ve JSON olarak serileştirilebilir.
- SVG görsel sunum katmanıdır; dekoratif geometri tek başına mekanik engel sayılmaz. Hareketin ortak, sunucu otoriteli hücre sözleşmesi `geometry.movementTerrain` altında saklanır: `blockedCells` geçişi kapatır, `difficultCells` hareket maliyetini artırır.
- İki hücre listesi de 5 fitlik kare koordinatlarıdır (`{x,y}`), sahne kaydında sınır/tekrar/şema denetiminden geçer ve 23 mekân ailesinin tamamında aynı şekilde uygulanır.
- Üreticinin görsel olarak çizdiği duvar, masa, kaya, sütun, su veya dekorun otomatik fiziksel çarpışma alanı olduğu varsayılmaz. GM, geçilemeyen kareleri ortak engel katmanında işaretler; böylece eski ve yeni sahneler aynı sunucu sözleşmesini kullanır.
- Oyuncu/NPC tokenları ve actorId karşılaşma bağlantısı mevcut şema ve sunucu yetki sözleşmesini korur.
- Yeni türler eski yedi türün geometri üreticilerine dokunmaz; eski dört türün v1.0.0 geometrisi için regresyon testi korunur.
- Town Forge ayrıntılı sahne üreticisi değildir; üst ölçekli yerleşim krokisi sağlayıcısı olarak kalır.


## 1.5.0 — Yeni mekân aileleri

| Tür | Kullanım | Üretilen içerik |
|---|---|---|
| Bataklık / Sazlık (`bataklik`) | Sulak alan keşfi ve pusu | Havuz, sazlık, adacık, tahta geçit, ölü ağaç, su kanalı |
| Çöl / Vaha / Kanyon (`col`) | Çöl yolculuğu | Kum sırtı, kanyon, vaha, palmiye, kuyu ve kamp |
| Kar / Buzul / Tundra (`tundra`) | Soğuk çevre | Kar seti, buzul, yarık, donmuş göl, mağara ağzı |
| Harabe / Kayıp Şehir (`harabe`) | Antik yerleşim | Sokak, meydan, yıkık yapı, kırık duvar, sütun, enkaz |
| Gemi / Güverte (`gemi`) | Deniz yolculuğu/savaş | Gövde, güverte, kamaralar, direk, yelken, ambar, top |
| Malikâne / Saray (`malikane`) | Sosyal keşif/baskın | Ana salon, kanatlar, oda grupları, bahçe, hizmet geçidi |
| Kale Altı Zindanı (`kale_alti_zindan`) | Hisar mahzeni/hapishane | Hücreler, gardiyan, sorgu, oubliette, şapel, kript, kaçış |
| Tarikat Mabedi (`tarikat_mabedi`) | Gizli örgüt sığınağı | Gizli giriş, geçit, ritüel salonu, sunak, put, inisiyasyon, arşiv |

Her yeni türün kendi geometri fonksiyonu ve `RD` çizicisi vardır; sahne JSON şeması v1 olarak kalır.
