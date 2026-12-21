# Anlatım Çözümü

GM Masası için Anlatı Yönetmeni V1 prototipi ve teknik değerlendirme.

- `Cozum_Raporu.md` — kaynak incelemesi, riskler, Elyra/Lorian örneği ve test planı
- `A16_33_6_Anlati_Yonetmeni_PROTOTIP.html` — A16.33.5 tabanlı bağımsız deneysel HTML
- `build_narrative_prototype.cjs` — orijinal HTML'den prototip üretimi
- `test_narrative_prototype.cjs` — sentetik doğrulama

HTML'den varsayılan Supabase bağlantısı çıkarıldı. Test ortamının bağlantı ayarlarını yerel olarak girin. Üretim anahtarlarını depoya eklemeyin. Mevcut uygulama dosyaları ve SQL değiştirilmedi.

Node.js ile test çalıştırma

```sh
node test_narrative_prototype.cjs kaynak_A16_33_5.html A16_33_6_Anlati_Yonetmeni_PROTOTIP.html
```

Prototipi yeniden üretmek için

```sh
node build_narrative_prototype.cjs kaynak_A16_33_5.html prototip.html
```

Üretim betiği kaynak dosyanın bağlantı ayarlarını korur. Herkese açık paylaşmadan önce bunları kaldırın. Canlı entegrasyon ve gerçek model A/B testi henüz yapılmadı.

## Anlatı Laboratuvarı

`Anlati_Laboratuvari_V1.html` çevrimdışı, tarayıcıda açılan manuel anlatı değerlendirme alanıdır. On sabit senaryo içerir. Her senaryo için test girdisini kopyalayın, GM/model yanıtını laboratuvardaki metin alanına yapıştırın, beklenen davranış kontrol listesini ve 1–5 kalite puanlarını doldurun. Sonuçları JSON olarak dışa aktarabilirsiniz.

- Harici betik, stil kütüphanesi, Supabase veya API bağlantısı kullanmaz.
- Modeli kendisi çalıştırmaz; model çıktısının kaydedilip değerlendirilmesini sağlar.
- Test verileri sentetiktir; canlı kampanya veya gerçek oyuncu kaydı kullanmaz.
- Senaryo girdileri gerçek bir `GM_UPDATE_V4` paketinin yerini almaz. Önce anlatı davranışını kontrollü koşullarda sınamak içindir.

Dosyayı GitHub'dan alıp bilgisayarda kaydedin; sonra tarayıcıda yerel dosya olarak açın.

## Otomatik testler

Araştırma dalına gönderilen ilgili her değişiklikte GitHub Actions aşağıdaki üç test dosyasını çalıştırır:

```sh
node --test "Anlatım Çözümü/tests/narrative/scene-context.test.cjs"
node --test "Anlatım Çözümü/tests/narrative/audit.cjs"
node --test "Anlatım Çözümü/tests/narrative/lab-ui.test.cjs"
```

İlk komut yeni saf sahne bağlamı çözümleyicisini sınar. İkinci komut A16.33.6 prototipindeki mevcut NPC seçimi, bağlam sıkıştırma, V4 paketleme ve kaynak akışını denetler. Üçüncü komut çevrimdışı laboratuvar sayfasının senaryo verilerini, arayüz bağlarını ve betik sözdizimini denetler. `REPRO` testlerinin yeşil olması, adında belirtilen mevcut kusurun hâlâ üretilebildiğini gösterir; düzelme anlamına gelmez.
