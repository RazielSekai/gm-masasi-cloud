# D&D 5e 2014 — Kap İçeriği ve Kapasite Doğrulaması V1

**Tarih:** 2026-12-28  
**Dal:** `feature/equipment-rules-v1-container-storage`  
**Kanonik kural kaynağı:** D&D 5e 2014 / Kanguen 5eTürkçe Quick Reference

## Amaç

PR #65 ile katalog ve taşıma kapasitesi görünür olmuştu; bu dilim, envanterde hangi eşyanın hangi kaba yerleştirildiğini kalıcı hâle getirir. Kap içeriği karakterin envanterindeki eşya örneğine bağlanır ve kayıt öncesinde kaynakta belirtilen pound sınırı doğrulanır.

## Veri modeli

Her envanter eşyası için isteğe bağlı `containerInstanceId` alanı vardır. Alan boşsa eşya karakterin genel envanterindedir. Doluysa aynı envanterdeki bir kap örneğine işaret eder.

- Eski karakter kayıtlarında alan bulunmuyorsa boş kabul edilir.
- Kap silinirse o kaba bağlı eşyalar silinmez; bağlantıları kaldırılır ve genel envantere döner.
- Eşya kuşanıldığında kap bağlantısı kaldırılır.
- Kap eşyaları yığılamaz.
- Bir kap başka bir kabın içine konamaz.
- Binek, araç ve binek zırhı gibi kişisel taşınmayan kayıtlar kap içine yerleştirilemez.

## Otomatik doğrulanan kural

Katalogda açık pound sınırı bulunan kaplar:

- Sırt Çantası: 30 lb
- Sepet: 40 lb
- Sandık: 300 lb
- Kese: 6 lb
- Çuval: 30 lb

İçerik toplamı eşyanın ağırlığı × miktar olarak hesaplanır. Sınırı aşan taşıma ilişkisi kaydedilmez. Ağırlığı kaynağında bulunmayan bir eşya da kapasitesi doğrulanabilir bir kaba yerleştirilemez.

Kap içeriği karakterin toplam taşıma ağırlığı içinde kalmaya devam eder. Kapın kendi ağırlığı da envanterdeki ayrı eşya kaydı üzerinden bir kez sayılır.

## Otomatik uygulanmayan veriler

Kanguen tablosunda hacim veya sıvı kapasitesi bulunan ancak katı eşya için pound sınırı olmayan kaplar (ör. Varil, Kova, Matara, Şişe) envanterde gösterilir; bu dilimde genel eşya depolama hedefi olarak sunulmaz.

Sebep: eşyaların çoğu için kaynakta fit küp cinsinden hacim bulunmuyor. Eşya başına kaynakta olmayan hacim değeri uydurulmadığı için hacim sınırı otomatik doğrulanamaz. Sıvı kapasitesi de katı eşya hacmi yerine kullanılamaz.

İç içe kaplar, kap içine para kesesi yerleştirme, binek yükünün otomatik toplanması ve hacim tabanlı doğrulama sonraki dilimlere bırakılmıştır.

## Entegrasyon ve güvenlik

- Kural çekirdeği: `equipment2014/equipment-rules.v1.cjs`
- Üretim standalone HTML içindeki gömülü kopya, kaynak modülle birebir aynı olmalıdır.
- Envanter UI'si kap seçimini sunar; kayıt öncesi `validateContainerAssignments` çalışır.
- Kapasite hatası karakter kaydından önce reddedilir.
- Eski veya geçersiz kap bağlantısı temizlenirse eşya örneği korunur; yalnızca geçersiz bağlantı kaldırılır.
- Supabase migration, Edge Function, canlı oda, karakter verisi veya canlı veritabanı değiştirilmedi.

## Kabul testleri

Test paketi şu davranışları kapsar:

1. Kaynağı bilinen eşya, kapasitesi açık kap içine yerleştirilebilir.
2. Kap pound sınırı aşılırsa kayıt geçersizdir.
3. Kaynak ağırlığı bilinmeyen eşya kaba konamaz.
4. Kuşanılmış eşya ve iç içe kap reddedilir.
5. Yalnızca hacim/sıvı kapasitesi bulunan kap, pound kapasitesi varmış gibi kullanılamaz.
6. Eksik kap referansı ve kendine referans reddedilir.
7. Legacy kayıtta kap alanı yoksa varsayılan serbest envanter davranışı korunur.
8. Kap eşyası yığılamaz; kuşanma depolama bağını kaldırır.
9. Kap kaldırıldığında içindeki eşyalar silinmeden serbest envantere döner.

## Bilinçli sınırlar

Bu sürüm tam bir depolama/lojistik simülatörü değildir. Hacim doğrulaması, nested bags, para biriminin belirli bir kaba atanması, binek yükünün tek tek eşya üzerinden hesaplanması ve kapasite aşımının hareket/eylem girişinde küresel engel olarak uygulanması bu paketin dışındadır.

Önceki aşamalar:
- [Ekipman kuralları denetimi](DND5E_2014_EQUIPMENT_RULE_AUDIT_V1.md)
- [Ekipman kataloğu ve taşıma kapasitesi V1](DND5E_2014_EQUIPMENT_CATALOG_CAPACITY_V1.md)
