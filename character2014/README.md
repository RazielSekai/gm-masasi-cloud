# 2014 Karakter ve Sınıf İlerleme Motoru

## Kapsam

Bu paket D&D 5e 2014 karakter ilerlemesini kampanyadan ve odadan bağımsız, saf JavaScript fonksiyonlarıyla projekte eder. Kanonik veri catalog/classes.v1.json içindedir. engine/progression-engine.v1.mjs bu veriyi kullanır; herhangi bir veritabanı, tarayıcı API'si veya ağ erişimi yapmaz.

`deriveCharacterProgression(catalog, character, context)` üçüncü parametresi geçici türetilmiş veri içindir: `context.effectiveAbilityScores` (envanter etkileri uygulanmış yetenek skorları) ve `context.inventoryActiveBonuses.maxHpPerLevelBonus` (envanter çözümleyicisinin etkin seviye başına can bonusu). Bu değerler karakter JSON'una yazılmaz; sunucu entegrasyonu aynı envanter çözümleyicisinden üretip iletmelidir. Bağlam verilmezse motor karakterin kendi yetenek skorları ve sıfır envanter bonusu ile çalışır.

## Çalıştırma

    node --test character2014/tests/progression-engine.v1.test.mjs

Ana CI bu komutu çalıştırır.

## Sağlanan hesaplar ve doğrulamalar

- XP eşiklerinden 1–20 karakter seviyesi ve toplam seviyeye göre uzmanlık bonusu.
- 12 sınıfın Hit Die, kurtulma yeterlilikleri, sınıf özellikleri ve alt sınıf özelliklerinin kazanıldığı seviyeler.
- Alt sınıf seçiminin sınıfın kendi açılma seviyesinde bulunması ve katalogdaki bir alt sınıfa karşılık gelmesi.
- Sınıf seviyeleri bazında ASI/hüner yuvaları, tekrar eden seçimlerin ve hatalı seçim biçimlerinin denetimi.
- 2014 çoklu sınıf önkoşulları, sınıfa özel seviyeler, toplam Hit Dice havuzu ve çoklu sınıf büyü yuvası hesabı.
- Sabit ortalama veya kayıtlı zar sonucu HP artışı, ilk sınıf seviyesindeki tam Hit Die, CON değişiminden doğan mevcut/maksimum HP farkı ve Tepe Cüce ek HP'si.
- Çetin hünerinin seviye başına +2 maksimum canı; envanter çözümleyicisinden sağlanan etkin CON ve `maxHpPerLevelBonus` değerleriyle azami can hesabı ve Hit Die iyileştirmesi.
- Barbar Öfkesi, Ozan İlhamı, Kutsal Yönlendirme, Yabani Şekil, Savaşçı İkinci Soluk/Eylem Taşması/Yılmaz, Keşiş Ki, Paladin Kutsal Dokunuş/Kutsal Duyu, Sorcerer Büyü Kaynağı, Sehhar Ahit Yuvaları ve Büyücü Arcane Yenilenme kaynak hesapları.
- Ozan/rahip/druid/savaşçı/paladin/kolcu/düzenbaz/sorcerer/warlock/büyücü sınıflarının sınıf tablosundan cantrip, bilinen/hazırlanan büyü, büyü yuvası ve büyü yapma yeteneği projeksiyonu.
- Kısa ve uzun dinlenme kaynak yenilemesi. Uzun dinlenmede Hit Die geri kazanım sayısı sınırlandırılır; hangi zarların geri kazanılacağı oyuncu seçimine bırakılır.
- Harcanabilir kaynak için saf, değiştirmeyen önceki projeksiyondan türeyen işlem fonksiyonu.

## Karakter verisiyle uyumluluk

- Yeni/çoklu sınıf kaydı classLevels ve classOrder kullanabilir.
- Eski tek sınıflı kayıtlar class + level alanlarıyla çalışır.
- Eski abilityScores kaydında baseAbilityScores yoksa mevcut skorlar nihai kabul edilir; ırk bonusu ikinci kez eklenmez.
- Yeni kayıtlarda baseAbilityScores, racialBonuses ve asiBonuses ayrı tutulmalıdır.
- Önceki kaynak bakiyeleri classResources altında <classKey>.<resourceKey> kimliğiyle korunabilir.

## Önemli sınır

Bu sürüm bir ilerleme ve durum projeksiyonu/doğrulama çekirdeğidir. Katalogdaki tüm özellik metinlerini karaktere kazandırır ve tanımlanmış sınıf kaynaklarını hesaplar; fakat her bir özelliğin savaş sırasında tüm yan etkilerini (örneğin tüm alt sınıf manevraları, aura hedefleme, dönüşüm, büyü bileşenleri veya her invocation etkisi) tek başına otomatikleştirdiği anlamına gelmez.

Bu modül henüz dnd_save_character_v4, GM_UPDATE_V4 veya S-02 Combat Owner'a canlı yazma yapmaz. Kalıcı entegrasyon; sunucu tarafı transaction, revision/idempotency denetimi, eski kayıt uyumluluğu ve karakter onay akışını koruyan ayrı bir entegrasyon adımıdır. Bu yüzden doğrudan canlı karakter verisi değiştirilmez.

## Kaynak

Katalog 5eTürkçe / Kanguen 1.44.0 kaynak commit 73d7f5ba08ee9f8eeee9beb842c1aa626e868999 üzerinden sabitlenmiştir. PHB, XGE ve SCAG sınıf/alt sınıf girdileri dahildir. MIT lisans bildirimi catalog/KANGUEN_LICENSE_MIT.md içindedir.
