# Sahne ve Harita Motoru — Devir ve Geliştirme Sahipliği

**Tarih:** 2026-12-26  
**Durum:** Cloud devir aşaması kapatıldı. Bundan sonraki geliştirme, entegrasyon, doğrulama ve nihai sürüm çalışmaları GM Masası ana geliştirme ekibi tarafından yürütülecek.

## Karar

Sahne/Harita Motoru Cloud tarafından devredilmiş mevcut kaynak ve testleriyle korunur. Cloud'dan yeni geliştirme veya tamamlanma beklenmeyecektir. Buradan sonraki tüm teknik kararlar, düzeltmeler, geliştirmeler ve kabul testleri tarafımızca sahiplenilir.

## Eldeki kaynaklar

- Ana motor: `gm_scene/gm_scene_engine.js`
- Testler: `gm_scene/gm_scene_tests.js`
- Örnek sahne: `gm_scene/ornek_sahne_han_NERIS-001.json`
- Demo/önizlemeler ve teknik devir dokümanı bu dalda korunur.

## Başlangıç noktası ve dikkat

- Bu dal: `cloud/map-engine-handoff`
- Bu devir dalı, main'deki motor kaynaklarıyla karşılaştırıldığında `gm_scene/gm_scene_engine.js` ve `gm_scene/gm_scene_tests.js` için aynı içerik SHA'larını taşımaktadır. Dalın ilave içeriği esas olarak devir belgesi, demo, önizlemeler ve yardımcı araçlardır.
- Bu dal main'den geridedir; geliştirme için eski dalı doğrudan üretim/main tabanı gibi kullanmayın. Yeni uygulama çalışmaları güncel konsolide V5 geliştirme tabanından türetilmiş bir çalışma dalında yapılmalıdır. Bu kayıt yalnızca devir ve sahiplik bilgisini kalıcılaştırır.

## Bizim tamamlayacağımız kapsam

1. Mevcut sahne üreticilerini ve eski sahne JSON uyumluluğunu korumak.
2. Sahne dosyası üretimi, yüklenmesi, kalıcı oda/oturum kaydı ve sürüm/revizyon davranışını tamamlamak.
3. Harita üzerindeki oyuncu/NPC/nesne varlıklarını mevcut S-02 kimlik ve yetki modeliyle bağlamak.
4. Oyuncu ve GM arayüzlerini A16.35.1 normal S-02 deneyimine entegre etmek; bağımsız demo arayüzünü nihai ürün yerine koymamak.
5. V5 Runtime / sahne sahibi komutlarıyla gereken entegrasyon sınırlarını tanımlamak.
6. Deterministik üretim, kaydet/yükle, çok oyunculu eşzamanlılık, yetkilendirme, eski kayıt uyumluluğu, XSS/bozuk girdi ve performans kabul testlerini tamamlamak.
7. Otomatik testleri ve gerçek tarayıcı/çok oyunculu kabulünü geçmeden tamamlandı işareti vermemek.

## Değişmez ilkeler

- Main ve canlı Supabase bu sahiplenme notuyla değiştirilmiş değildir.
- Mevcut kaynaklar kaybolmayacak veya sıfırdan gelişigüzel yeniden yazılmayacaktır.
- Test edilmemiş staging/üretim bağlantısı çalışıyor diye sunulmayacaktır.
- Oyuncu deneyimi normal S-02 arayüzü üzerinden olmalıdır; ayrı, geçici demo ürün sayılmaz.

**Karar:** Sahne/Harita Motorunun bundan sonraki geliştirme sorumluluğu bizdedir. Cloud devir görevi bu noktada tamamlanmış kabul edilir.
