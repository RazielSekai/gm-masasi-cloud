# Ortak Savaşçı / Hedef Motoru — Devir ve Geliştirme Sahipliği

**Tarih:** 2026-12-26  
**Durum:** Cloud/önceki teslimat aşaması kapatıldı. Bundan sonraki geliştirme, V5 entegrasyonu, güvenli DB bağlantısı, doğrulama ve nihai sürüm çalışmaları GM Masası ana geliştirme ekibi tarafından yürütülecek.

## Karar

Mevcut A16.16 ortak savaşçı/hedef motoru kaynakları, adapter'ı, şemaları, testleri ve devir belgeleri korunur. Cloud'dan yeni geliştirme veya tamamlanma beklenmeyecektir. Bundan sonraki mimari kararlar, eksiklerin giderilmesi, V5 entegrasyonu ve kabul testleri tarafımızca sahiplenilir.

## Eldeki kaynaklar

- Saf mekanik çekirdek: `GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU/src/combatant-engine.v1.js`
- A16.15 adapter'ı: `GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU/src/combatant-a16-adapter.v1.js`
- Şemalar, örnekler, altın vektörler, testler ve SQL taslakları aynı pakette.
- Tur çözümleyici: `GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU/GM_SAVAS_MOTORU_0/combat-turn-engine.js`
- Tur çözümleyici testleri: `GM_MASASI_A16_16_ORTAK_SAVASCI_MOTORU/GM_SAVAS_MOTORU_0/combat.test.js`

## Eldeki kanıt ve açık sınır

- Saf ortak savaşçı çekirdeği ve adapter için teslim edilmiş test raporu **103/103 otomatik test geçti** sonucunu kaydediyor.
- Mevcut ana CI, paket testleri ve ana kaynakta bulunan ilgili motor testlerini çalıştırıyor.
- Bu 103 test; çekirdek, adapter ve bellek içi RPC referans modeline ait kanıttır. Gerçek Supabase/PostgreSQL dağıtımı veya gerçek tarayıcı entegrasyonu kanıtı değildir.
- Paket README'si açıkça SQL'i `PROPOSED / NOT DEPLOYABLE` olarak tanımlar. Gerçek DB sözleşmesi, migration doğrulaması, staging Supabase ve A16.35.1 entegrasyonu tamamlanmamıştır.
- `combat-turn-engine.js` ayrı tur/aksiyon çözümleyicisidir; ortak savaşçı çekirdeği ve V5 Combat Owner ile görev sınırları netleştirilmeden ikinci bir savaş/iniş çıkış otoritesi yapılmayacaktır.
- Ölüm kurtarmaları, 2014 kurallarına göre nihai kabul ve Spell Engine entegrasyonu bu teslimatın tamamlandı olduğu anlamına gelmez; ilgili ayrı tasarım/entegrasyon sınırları korunacaktır.

## Başlangıç noktası ve dikkat

- Bu devir dalı: `work/combat-rules-engine-v1`
- Bu dal güncel main'in gerisindedir ve main'e göre kendine özgü ileri commit içermemektedir. Bu nedenle yalnızca tarihsel teslimat/devir referansı olarak tutulur.
- Yeni geliştirme eski dal tabanında sürdürülmemelidir. Güncel ve konsolide V5 feature tabanından türetilmiş yeni bir çalışma dalı kullanılmalıdır. Gerekli kaynaklar main/V5 geliştirme tabanında zaten korunmaktadır.
- Bu kayıt, motor kodunu veya SQL'i dağıtmaz; yalnızca sahipliği ve devir kararını kaydeder.

## Bizim tamamlayacağımız kapsam

1. A16.16 çekirdeğini, A16.15 referans paritesini ve mevcut testleri korumak.
2. Çekirdek savaşçı/hedef durum yönetimi ile tur/aksiyon/initiative sahipliğini net sözleşmelerle ayırmak; tek otorite ve tek koordinat sistemi kuralını korumak.
3. V5 Runtime / Combat Owner / S-02 izin ve receipt akışıyla gerçek bağlantıyı kurmak.
4. Gerçek Supabase şemasını ve DB sözleşmesini doğrulamak; önerilen SQL'i doğrudan dağıtmak yerine önce geçici PostgreSQL, sonra staging kabulünden geçirmek.
5. Hasar, healing, temp HP, durum/etki, süre, kurtarma, idempotency, revision, concurrency ve GM/oyuncu yetkilerini uçtan uca doğrulamak.
6. A16.35.1 normal S-02 arayüzüne GM ve oyuncu aksiyonlarını bağlamak.
7. Mevcut `combat-turn-engine.js` için ayrı test/CI kapsamı eklemek; mekanik hesapları Gemini'ye bırakmamak.
8. Gerçek çok oyunculu tarayıcı kabulü ve regresyon testleri geçmeden tamamlandı işareti vermemek.

## Değişmez ilkeler

- D&D 5e **2014** kuralları esas alınır; 2024 kuralları karıştırılmaz.
- V5 Combat Owner tek encounter/initiative yetki sınırıdır; eski motor ikinci ve bağımsız otoriteye dönüşmez.
- Oyuncu karakterleri mevcut oyuncu karakteri kaydında kalır; NPC savaşçı kayıtları bunları kopyalamaz.
- Henüz doğrulanmamış SQL `deployable` işaretlenmez.
- Main ve canlı Supabase bu sahiplenme notuyla değiştirilmiş değildir.
- Oyuncular PowerShell, SQL veya UUID kopyalama adımlarıyla uğraşmaz; normal S-02 arayüzü hedeflenir.

**Karar:** Ortak Savaşçı/Hedef Motorunun bundan sonraki geliştirme ve V5 entegrasyon sorumluluğu bizdedir. Önceki Cloud teslimat aşaması bu noktada tamamlanmış kabul edilir.
