# Anlatım Çözümü

GM Masası için Anlatı Yönetmeni V1 prototipi ve teknik değerlendirme.

- `Cozum_Raporu.md` — kaynak incelemesi, riskler, Elyra/Lorian örneği ve test planı
- `A16_33_6_Anlati_Yonetmeni_PROTOTIP.html` — A16.33.5 tabanlı bağımsız deneysel HTML
- `build_narrative_prototype.cjs` — orijinal HTML'den prototip üretimi
- `test_narrative_prototype.cjs` — sentetik doğrulama

HTML'den varsayılan Supabase bağlantısı çıkarıldı. Test ortamının bağlantı ayarlarını yerel olarak girin. Üretim anahtarlarını depoya eklemeyin. Bağımsız HTML prototip, mevcut uygulama dosyalarından ayrı kalır. Anlatı Yönetmeni V1'in yönetmenlik talimatı ayrıca PR #25 dalında Gemini Orchestrator'ın yalnızca oyuncuya dönük anlatıcı çağrısına bağlanmıştır; yönetmen talimatını içeren `gm-orchestrator` v8 yalnızca ayrı `gm-masasi-gemini-test` projesine dağıtılmıştır; ana/canlı projeye dağıtılmamıştır. Gerçek Gemini oyun çağrısı ve kör A/B testiyle doğrulanmamıştır.

Node.js ile test çalıştırma

```sh
node test_narrative_prototype.cjs kaynak_A16_33_5.html A16_33_6_Anlati_Yonetmeni_PROTOTIP.html
```

Prototipi yeniden üretmek için

```sh
node build_narrative_prototype.cjs kaynak_A16_33_5.html prototip.html
```

Üretim betiği kaynak dosyanın bağlantı ayarlarını korur. Herkese açık paylaşmadan önce bunları kaldırın. Canlı entegrasyon ve gerçek model A/B testi henüz yapılmadı.
