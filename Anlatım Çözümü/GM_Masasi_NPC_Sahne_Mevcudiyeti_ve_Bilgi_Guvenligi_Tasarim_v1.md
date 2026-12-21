# GM Masası — NPC Sahne Mevcudiyeti ve Bilgi Güvenliği Tasarımı V1

**Hazırlayan:** Kamil  
**Tarih:** 21 Aralık 2026  
**Depo:** RazielSekai/gm-masasi-cloud  
**Çalışma dalı:** research/narrative-audit-harness  
**Durum:** Tasarım incelemesi — uygulama değişikliği değildir

---

## 1. Karar özeti

İlk güvenli geliştirme adımı, anlatıcıya daha fazla talimat eklemek değil; hangi NPC'nin gerçekten sahnede bulunduğunu ve hangi NPC'nin hangi bilgiyi gerçekten öğrendiğini güvenilir biçimde belirlemektir.

Mevcut A16.33.6 prototipindeki sahne NPC seçimi üç ayrı kaynağı tek bir “sahnede bulunuyor” listesinde birleştiriyor:

1. Aktif savaş sırasındaki NPC katılımcıları.
2. NPC kaydındaki açık mevcudiyet işaretleri.
3. Serbest sahne metninde NPC adının veya konumunun geçmesi.

Üçüncü kaynak mevcudiyet kanıtı değildir. Bir karakterin adının anılması, o karakterin sahnede bulunduğunu göstermez. Aynı şehirde bulunmak da aynı odada veya konuşmada bulunmak demek değildir.

Benzer biçimde, anlatı metninde NPC adı, ipucu adı ve “öğrenme/duyma/görme” fiilinin birlikte aranması, bilginin doğru NPC'ye ulaştığını kanıtlamaz. Bu yaklaşım yanlış bilgi edinme kayıtlarına yol açabilir.

**V1 tasarım kararı:**
- Sahne mevcudiyeti yalnızca yapılandırılmış, güncel ve kaynağı bilinen kanıtla belirlenmeli.
- NPC'nin bilgi edinmesi serbest anlatı metninden çıkarılmamalı.
- Kanıt yoksa sistem bilgi eklememeli; belirsizliği korumalı.
- Mevcut GM_UPDATE_V4 sözleşmesi, mekanik doğrulama ve oyuncu akışı korunmalı.
- İlk aşamada yeni tablo veya canlı SQL değişikliği yapılmamalı.

Bu belge, hangi kaynakların yeterli kanıt sayılacağını ve ileride yapılacak düzeltmelerin nasıl test edileceğini tanımlar. Doğrudan uygulama talimatı değildir.

## 2. İncelemede doğrulanan kaynak durumu

### 2.1 GitHub'da erişilebilen dosyalar

Aşağıdaki dosyaları çalışma dalı ve ana dal üzerinden okuyabildim:

- Anlatım Çözümü/tests/narrative/audit.cjs
- Anlatım Çözümü/tests/narrative/fixtures.json
- Anlatım Çözümü/tests/narrative/README.md
- Anlatım Çözümü/A16_33_6_Anlati_Yonetmeni_PROTOTIP.html
- Anlatım Çözümü/build_narrative_prototype.cjs
- Anlatım Çözümü/test_narrative_prototype.cjs
- Anlatım Çözümü/GM_Masasi_Anlati_Motoru_Bagimsiz_Denetim_v1.md (docs/anlati-motoru-bagimsiz-denetim-v1 dalında)

### 2.2 Kaynak sınırı

A16_32_ANLATI_MOTORU_MIGRATION.sql dosyası main dalında bulunmuyor; ancak ChatGPT Kütüphanesindeki asıl dosyayı bu inceleme sırasında bulup doğrudan okudum. A16.33.5 kaynak HTML'si ise GitHub main dalındaki Anlatım Çözümü klasöründe bulunamadı.

Aşağıdaki SQL bulguları artık yalnızca bağımsız denetim raporuna dayanmıyor; Kütüphanedeki A16.32 migration metninden de doğrulandı. Bununla birlikte bu, migration'ın Supabase üzerinde çalıştırıldığını veya canlı fonksiyonların bu dosyayla aynı olduğunu kanıtlamaz. Canlı şema ve dağıtım durumu hâlâ doğrulanmadı.

### 2.3 Test düzeneği hakkında düzeltme

Mevcut test düzeneği yararlı bir başlangıçtır. Bununla birlikte:
- Bilinen kusurları yeniden üreten testler REPRO olarak işaretlenmiş. Bu testlerin başarılı olması kusurun giderildiği anlamına gelmez.
- SQL dosyası verilirse iki ek statik SQL testi çalışıyor; dosya verilmezse bu bölüm atlanıyor.
- Üç oyunculu örnek katkılar fixtures.json içinde tanımlı, fakat audit.cjs içinde her üç katkının gerçek paket çıktısında korunduğunu doğrulayan ayrı bir veri odaklı test bulunmuyor.
- Çelişen oyuncu hamlelerinin doğru biçimde duraklatıldığını/çözüme bırakıldığını doğrulayan davranış testi yok.
- Önizleme ve kopyalama farkı, gerçek panoya yazılan baytları kıyaslayarak değil, kaynak kod akışını statik kontrol ederek inceleniyor.
- İki sekmeli yarış ve gerçek PostgreSQL eşzamanlılığı testi yapılmıyor.

Bu turda test komutlarını yeniden çalıştırmadım. Dolayısıyla önceki mesajdaki 17/17 sonucu bu tasarım incelemesinde yeniden doğrulanmış bir çalışma sonucu olarak sunulmamalı. Test sayısı, SQL dosyasının sağlanmasına göre değişiyor.

## 3. Mevcut kodda gözlenen davranış

A16.33.6 içinde narrativeSceneNpcIdsV1 fonksiyonu:
- Aktif savaş sırasındaki actorType=npc katılımcılarını ekliyor.
- NPC kaydında in_scene, is_present, present veya scene_presence=present işaretlerinden birini bulursa NPC'yi ekliyor.
- NPC adı veya location/last_location değeri sahne metninin içinde geçerse NPC'yi ekliyor.
- Sonuç listesini ilk sekiz NPC ile sınırlıyor.

İlk iki kaynak, güncellik ve veri kökeni doğrulanırsa kullanılabilir. Son iki metin eşleşmesi güvenilir sahne mevcudiyeti kanıtı değildir.

Ayrıca bu HTML kaynak kopyasında in_scene, is_present, present ve scene_presence alanları yalnızca narrativeSceneNpcIdsV1 içinde okunuyor; bu alanları üreten veya sahne değişiminde temizleyen başka bir yazma noktası bu dosyada bulunmuyor. Bunların gm_memory içindeki model güncellemelerinden mi, başka bir servis/RPC'den mi geldiği henüz doğrulanmış değil. Bu alanların kökeni, güncelliği ve yaşam döngüsü bulunmadan boolean değerleri güvenilir kabul edilmemeli.

GM_UPDATE_V4 şablonu ayrıca ne.v=2 nesnesini ve ne.state_updates.relationship_deltas / ne.state_updates.npc_knowledge_updates dizilerini içeriyor. Yani bilgi güncellemesi serbest metnin dışında yapılandırılmış bir öneri olarak zaten temsil ediliyor. Ancak buildPacketSectionsV4 içindeki yönerge, learned_fact_refs için anlatıda NPC adı, ipucu başlığı ve öğrenme eylemi bulunmasını istiyor. Bu, SQL'deki metinsel eşleşmeyle birlikte kullanıldığında bir önerinin kanıta dönüşmesi riskini taşıyor. Düzeltilecek yer alanın varlığı değil, kabul yetkisinin kaynağı ve doğrulama kuralıdır.

formatNarrativeContextV1:
- NPC'nin gizli gündemini,
- bilinen ve bilinmeyen ipucu referanslarını,
- oyuncuyla ilişki değerlerini,
- oturum gerilim ve kanca alanlarını

anlatı metnine ekliyor. Önceki anlatı tonu ve NPC tepkileri aynı kapsamla biçimlendirilmiyor. Bilinen/bilinmeyen ipuçları çoğunlukla referans kimlikleri olarak aktarılıyor; modelin bunların içeriğini anlaması için referansın bağlam metni de gerekebilir.

compactNarrativeContextV1:
- Özel gündemi kısaltıyor.
- Bilinen ve bilinmeyen referans listelerini sınırlandırıyor.
- Atlanan öğelerin sayısını bir özet alanında tutuyor.

Atlanan bir referansın aktarım dışında kalması, o bilginin NPC tarafından bilinmediği anlamına gelmez. “Listede görünmüyor” ile “NPC bilmiyor” ayrımı korunmalı.

A16.32 SQL'de dnd_get_narrative_context_v1 için doğrudan doğrulananlar:
- RPC, p_npc_ids listesinin en fazla sekiz kayıt olmasını ve tekrar içermemesini kontrol ediyor.
- Her NPC kimliğinin odanın Külliyatı veya gm_memory.npcs listesinde bulunmasını doğruluyor. Bu, NPC'nin fiziksel olarak sahnede bulunduğunu doğrulamıyor.
- v_fact_refs değerini gm_memory.clues içindeki tüm ipucu kimliklerinden oluşturuyor; sahneye özel bir filtre görünmüyor.
- RPC, narrative_session_state satırına active_scene_npc_ids ve active_scene_fact_refs yazarak kalıcı durumu değiştiriyor. Bu nedenle fonksiyon salt okunur değil; farklı sekmelerin bağlam çağrıları aynı oda satırını birbirinin üzerine yazabilir.

A16.32 SQL'de dnd_apply_gm_update_v4 için doğrudan doğrulananlar:
- ne.state_updates.npc_knowledge_updates öğeleri yalnızca knowledge_npc_id, known_fact_refs, learned_fact_refs ve unaware_fact_refs anahtarlarını kabul ediyor. Öğeye kaynak olay kimliği, mesaj alıcısı veya tanıklık kanıtı ekleyen bir alan mevcut değil.
- Öğedeki NPC'nin narrative_session_state.active_scene_npc_ids listesinde bulunması isteniyor. Ancak bu liste yukarıdaki bağlam RPC'si tarafından son çağrıya göre yazılıyor.
- learned_fact_refs öğelerinin active_scene_fact_refs içinde bulunması isteniyor; fakat bu liste o anki sahneye özgü değil, gm_memory içindeki bütün ipuçlarından oluşuyor.
- Her learned_fact_ref için NPC adı ve ipucu başlığı v_reply_lower yanıtının herhangi bir yerinde aranıyor; öğrenme/duyma/görme fiili de yine yanıtın tamamında aranıyor. Bu eşleşmeler aynı olay, aynı cümle veya aynı alıcı bağlamı içinde olmak zorunda değil.
- Sunucu known_fact_refs listesindeki kayıtların ya NPC'nin eski bildikleri ya da aynı öğedeki learned_fact_refs içinde olmasını; unaware_fact_refs kayıtlarının da aktif referans listesinde veya eski bilinmeyenlerinde bulunmasını denetliyor. Bu kimlik tutarlılığı kontrolleri yararlı ve korunmalı.

Dolayısıyla risk yalnızca modelin kötü anlatı yazması değil: sahne katılımcısı listesi bağlam çağrıları arasında değişebilir ve öğrenme doğrulaması belirli bir olayın doğru NPC'ye ulaştığını kanıtlamıyor.

## 4. Temel kavramsal ayrım: NPC mevcudiyeti üç seviyeli olmalı

Sistem “NPC bu sahnede mi?” sorusunu tek bir metin eşleşmesiyle cevaplamamalı.

### 4.1 Kesin sahne katılımcısı

NPC'nin o anki sahnede bulunduğunu doğrulayan güncel ve yapılandırılmış kanıt vardır.

Örnek kanıtlar:
- Aktif savaş durumunda aynı oda ve geçerli karşılaşmaya bağlı NPC aktör kimliği.
- GM'nin veya oyun sisteminin ilgili sahneye NPC'yi açıkça eklediği yapılandırılmış olay.
- Mevcut sahne örneğine bağlı ve hâlâ geçerli sahne mevcudiyeti kaydı.
- NPC'nin açıkça hedef/alıcısı olduğu ve sistem tarafından teslim edildiği doğrulanan doğrudan konuşma olayı.

Bu NPC, özel anlatı bağlamı alabilir. Ancak sahnede bulunması, her şeyi duyduğu veya gördüğü anlamına gelmez.

### 4.2 Yakın/aynı konumdaki aday

NPC aynı şehirde, binada, mahallede veya genel konumda olabilir; ancak sahnede bulunduğu kanıtlanmamıştır.

Örnek:
- Sahne “Velmora kapısı” yakınında geçerken NPC'nin genel location alanı “Velmora”.
- Oyuncular bir atölyeden ayrıldıktan sonra Elyra'nın konum kaydında hâlâ aynı şehir görünmesi.

Bu NPC sahne katılımcısı olarak seçilmemeli. Konum eşleşmesi yalnızca olası karşılaşma adayı belirlemeye yarayabilir. Adayın özel gündemi veya gizli bilgileri anlatıcıya otomatik olarak verilmemeli.

### 4.3 Yalnızca adı anılan / geçmişteki NPC

NPC'nin ismi sahne metninde geçiyor olabilir. Bu yalnızca anlatı referansıdır.

Örnek:
- Oyuncular handa oturup Elyra'nın önceki sözünü konuşuyor.
- Bir oyuncu “Nöbetçi Kaptan bizi arıyor olabilir” diyor.
- Bir NPC geçmişte yaşanan olayı anlatıyor.

Bu NPC o anda sahneye dahil edilmemeli. İsmi veya geçmiş olayı anlatıda anmak, mevcudiyet oluşturmaz.

## 5. Sahne katılımcısı seçimi için önerilen kural

### 5.1 Kanıt hiyerarşisi

Kaynaklar şu sırayla değerlendirilmeli:

1. **Geçerli savaş katılımcısı:** Savaş aktif, oda/karşılaşma kimliği doğru, aktör kimliği doğrulanmış ve NPC türü kesin.
2. **Güncel sahneye bağlı açık mevcudiyet:** Kayıt aktif oda ve sahne örneği/revizyonuyla eşleşiyor; eski sahneye ait değil.
3. **Doğrudan etkileşim alıcısı:** İlgili turdaki eylem/konuşma olayının alıcısı bu NPC ve olay teslim edilmiş.
4. **Bilinmiyor / aday:** Yalnızca genel konum veya isim eşleşmesi var. Katılımcı listesine alınmaz.

Serbest metin eşleşmesi hiçbir koşulda birinci üç kanıt seviyesinden biri sayılmamalı.

### 5.2 Mevcudiyet kaydının gerekli özellikleri

Mevcut sistemde aynı anlamı taşıyan doğrulanabilir alanlar varsa onları kullan. Yoksa aşağıdaki mantıksal özellikler tasarım hedefidir; bu belge bunları hemen veritabanına ekleme talimatı vermez:

- npc_id: Sabit NPC kimliği.
- room_id: Oda kimliği.
- scene_instance_id veya scene_revision: Mevcudiyetin hangi sahne örneğine ait olduğu.
- presence_status: present, nearby, absent veya unknown.
- source_type: combat_participant, gm_scene_placement, explicit_scene_event veya delivered_direct_message.
- source_event_id: Mevcudiyeti oluşturan olayın kimliği.
- valid_from_turn ve gerekirse valid_until_turn: Geçerlilik aralığı.
- updated_at: Son güncelleme zamanı.

Bir mevcudiyet kaydı yeni sahneye geçişte geçersiz hâle gelmeli. Sadece eski boolean değerinin true olması yeterli değil.

### 5.3 İlk güvenli davranış

İlk düzeltme aşamasında:
- İsim eşleşmesi kaldırılmalı.
- Konum metni eşleşmesi kaldırılmalı.
- Savaş katılımcıları yalnızca oda ve aktif karşılaşma doğrulaması yapılabiliyorsa alınmalı.
- Açık mevcudiyet boolean'ları ancak üretim ve temizlenme yaşam döngüsü doğrulandıktan sonra kullanılmalı.
- Kökeni belirsiz olan NPC'ler seçilmemeli; belirsizlik uyarısı kaydedilmeli.
- Sahne katılımcısı olmayan bir NPC hakkında oyuncunun konuşması mümkün olmalı; ancak o NPC'nin özel bağlamı gizlice sahneye taşınmamalı.

Bu, bazı NPC'lerin otomatik bağlama alınmasını geçici olarak azaltabilir. Bu bilinçli bir güvenlik tercihidir. Yanlış NPC'ye gizli gündem veya oyuncu bilgisi vermekten daha güvenlidir.

## 6. Sekiz NPC sınırı ve bağlam bütçesi

Mevcut fonksiyon ilk sekiz kimliği sessizce döndürüyor. Dokuzuncu ve sonraki NPC'lerin neden dışarıda kaldığını kullanıcı veya anlatıcı güvenilir biçimde göremeyebilir.

Tasarım kararı:
- Sekiz sınırının SQL/RPC tarafında da bir zorunluluk olup olmadığı kaynak migration ve canlı şema incelemesiyle doğrulanmalı.
- Katılımcı listesi sıralaması deterministik olmalı.
- Oyuncuyla doğrudan etkileşen ve savaşta olan NPC'ler öncelik almalı; yalnızca aday olanlar hiçbir zaman katılımcı kotasını tüketmemeli.
- Kesin katılımcı sayısı mevcut sınırı aşarsa sistem bunu açıkça raporlamalı. Sessizce NPC silip tüm sahneyi bağlam tamamlanmış gibi üretmemeli.
- Bir NPC'nin özel bağlamı aktarılmadıysa model o karakter için gizli hedef veya bilinmeyen bilgi uydurmamalı.
- Bütçe sıkıştırma raporu; çıkarılan NPC'leri, atlanan bilgi referanslarını ve kısaltılan alanları ayrı göstermeli.

İlk aşamada 8 sınırını artırma. Önce RPC sözleşmesini ve veri miktarını doğrula. Gerekirse sonraki sürümde sayısal sınır, çoklu sorgu veya bağlam gruplama tasarlanabilir.

## 7. NPC bilgi edinimi için önerilen güvenlik modeli

### 7.1 Olay metni kanıt değildir

Aşağıdaki durumlar bir NPC'nin bir bilgiyi öğrendiğini kanıtlamaz:
- NPC'nin adı anlatıda geçiyor.
- İpucu başlığı anlatıda geçiyor.
- “duydu”, “öğrendi”, “gördü” fiillerinden biri kullanılıyor.
- NPC ve ipucu farklı cümlelerde birlikte bulunuyor.
- Model, karakterin bilgiyi öğrendiğini kendi anlatısında iddia ediyor.

Anlatıcı dili sahneyi anlatır. Sunucuya ait bilgi yetkisini tek başına vermez.

### 7.2 Bilgi edinme kanıtı

Bir bilginin NPC'ye ulaşması, kaynağı belli bir oyun olayıyla temsil edilmeli.

Geçerli kanıt örnekleri:
- NPC'ye açıkça yöneltilmiş ve teslim edilmiş bir konuşma/mesaj.
- NPC'nin tanık olduğu ve algılayabildiği doğrulanmış bir olay.
- NPC'nin okuyabildiği veya inceleyebildiği doğrulanmış bir belge/nesne.
- Başka bir karakterin bilgiyi NPC'ye aktardığı açık ve doğrulanmış olay.
- GM'nin açıkça onayladığı bilgi aktarım olayı.

Tek başına sahnede bulunmak tüm olayları duyma/görme yetkisi vermez. Görüş, işitme, mesafe, engel, gizlilik ve olayın kime yöneltildiği ayrı koşullardır.

### 7.3 Bilgi durumu ile olay yorumu ayrılmalı

Bir NPC:
- Olayı doğrudan görmüş olabilir.
- Olay hakkında birinden duyum almış olabilir.
- Bir söylentiye inanıyor olabilir.
- Bir olgudan şüpheleniyor olabilir.
- Olayı yanlış yorumlamış olabilir.

Bunlar tek bir “biliyor” boolean değerine indirgenmemeli.

Gerekli kavramsal alanlar:
- fact_ref: Bilginin sabit kimliği.
- npc_id: Bilgiyi edinen NPC.
- source_event_id: Öğrenmeye sebep olan olay.
- acquisition_type: witnessed, heard_directly, told, read veya inferred.
- belief_status: confirmed, believes, suspects veya rumor.
- occurred_turn: Olayın oyun turu.
- evidence_reference: Kaynak eylem, tanıklık veya belge referansı.

Bu tablo/alan önerisidir; mevcut şemada karşılığı araştırılmadan eklenmemeli.

### 7.4 Bilgi edinme için V1 fail-closed kuralı

Önemli düzeltme: GM_UPDATE_V4 şablonunda zaten yapılandırılmış bir alan bulunuyor: ne.v=2 içindeki state_updates.npc_knowledge_updates. Bu alan bilgi edinme iddiasını learned_fact_refs ile taşıyor. Ancak A16.32 SQL'de kabul edilen öğe anahtarları yalnızca knowledge_npc_id, known_fact_refs, learned_fact_refs ve unaware_fact_refs. Belirli mesaj/olay kimliği, alıcı listesi veya tanıklık kanıtı yok.

Sunucu, NPC kimliğini son bağlam çağrısında yazılmış active_scene_npc_ids listesiyle, ipucu kimliğini ise active_scene_fact_refs listesiyle karşılaştırıyor. Fakat active_scene_fact_refs tüm gm_memory.clues kayıtlarından oluşturuluyor. Sonrasında NPC adı ve ipucu başlığı yanıtın herhangi bir yerinde, bir öğrenme fiili de yine yanıtın herhangi bir yerinde aranıyor. Bu nedenle yapılandırılmış bilgi güncelleme iddiası var, ancak iddia belirli bir olayın doğru NPC'ye ulaştığına dair kanıtla bağlanmıyor.

V1'de yeni bir üst seviye V4 alanı icat etmeye gerek yok. Önce mevcut ne.v=2 sözleşmesinin kanıt ihtiyacını nasıl karşılayabileceği tasarlanmalı. Mevcut tur kayıtları belirli bir NPC/fact_ref eşleşmesini doğrulamıyorsa learned_fact_refs otomatik kabul edilmemeli; ilgili bilgi eklemesi reddedilmeli veya GM incelemesine bırakılmalı.

Bu nedenle ilk güvenli sürümde:
- Serbest anlatı metninden otomatik bilinen ipucu ekleme yapılmamalı.
- Yalnızca mevcut sistemde zaten doğrulanmış yapılandırılmış olay kaynağı varsa bilgi kaydı güncellenmeli.
- Böyle bir kaynak yoksa bilgi edinme güncellemesi yapılmamalı ve durum insan/GM incelemesine bırakılmalı.
- Mevcut bilinen bilgi kayıtları salt bağlam sıkıştırması veya listeden çıkarma nedeniyle silinmemeli.
- “Bilinmeyen” listesinde bulunmayan bir bilgi, otomatik olarak bilinen sayılmamalı.
- Bilgi edinme iddiası reddedildiğinde mekanik tur veya diğer geçerli güncellemeler tekrar uygulanmamalı.

Bu kural bazı doğru bilgi edinmelerinin otomatik hafızaya yazılmasını geçici olarak geciktirebilir. Yanlış bilgi yayılmasını önlemek için kabul edilebilir bir güvenlik davranışıdır.

### 7.5 İleride kullanılabilecek işlem modeli

V2 veya sonraki sürümde yapılandırılmış bilgi edinme olayı eklenmesi gerekirse:
- Her olayın benzersiz event_id değeri olmalı.
- NPC, fact_ref ve source_event_id ayrı ayrı eşleşmeli.
- Olayın aynı oda ve tur içinde gerçekleştiği doğrulanmalı.
- Olay kaynağı ve NPC'nin erişim/algı koşulları denetlenmeli.
- Aynı event_id ikinci kez işlendiğinde tekrar yazım yapılmamalı.
- Olayın kendisi ile NPC'nin yorumu ayrı tutulmalı.
- GM veya oyuncu arayüzündeki yetkili onay yolu belirlenmeli.

Bu yapı mevcut V4'e yeni alan eklemeyi gerektiriyorsa, bu değişiklik ayrı protokol tasarımı ve geriye dönük uyumluluk incelemesi olmadan yapılmamalı. Mümkünse mevcut onaylı işlem alanları kullanılmalı. Uygun alan yoksa protokolün genişlemesi için ayrıca karar alınmalı.

## 8. Bağlam RPC'si ve eşzamanlılık

A16.32 migration üzerinde doğrulanan dnd_get_narrative_context_v1, okuma sırasında aynı oda için tek narrative_session_state satırına active_scene_npc_ids ve active_scene_fact_refs yazıyor. Sonraki dnd_apply_gm_update_v4 çağrısı bu oda-geneli son listeye dayanıyor. İki sekmeden farklı NPC listeleriyle bağlam alınırsa son çağrı öncekinin listesini değiştirebilir. Bu gerçek bir statik tasarım riskidir; fiili yarış davranışının izole PostgreSQL ortamında eşzamanlı entegrasyon testiyle gösterilmesi gerekir.

Önerilen sınır:
- Bağlam okuma işlemi salt okunur olmalı.
- Okuma sırasında global aktif sahne katılımcısı veya aktif ipucu listesi değiştirilmemeli.
- Bağlam, çağrıya özel bir snapshot olarak döndürülmeli.
- O snapshot room_id, turn_no ve mümkünse scene_revision ile bağlanmalı.
- Kalıcı katılımcı/mevcudiyet değişikliği gerekiyorsa ayrı, yetkilendirilmiş ve idempotent bir yazma işlemi olmalı.
- Paket hazırlanırken sahne revizyonu değişmişse eski snapshot sessizce kullanılmamalı; tekrar alınmalı veya paket geçersiz gösterilmeli.
- Aynı oda için iki sekmenin farklı bağlam okuması birbirinin durumunu değiştirmemeli.

İlk aşamada SQL'i değiştirmeden önce iki istemci/iki sekme senaryosuyla hatanın gerçek olup olmadığı izole veritabanında kanıtlanmalı. Canlı oda kullanılmamalı.

## 9. V4 protokol sınırı

Bu tasarımın ilk aşamaları GM_UPDATE_V4 üst düzey şemasını değiştirmez.

Korunacaklar:
- Oda, tur, request_id ve envanter batch/sequence eşleşmeleri.
- Mevcut parse ve schema doğrulaması.
- Mekanik işlemlerin sunucu otoritesi.
- Anlatı ve mekanik işlem sonuçlarının ayrı değerlendirilmesi.
- Mevcut tekrar/receipt/idempotency davranışı.
- Çok oyunculu hamlelerin oyuncu kimliğiyle korunması.

Anlatıcıdan gelen serbest metin, oyuncu kararı, zar, HP, eşya veya NPC bilgi yetkisi oluşturamaz.

V4 şablonunda ne.v=2.state_updates.npc_knowledge_updates alanı bulunduğu doğrulandı. Doğrulanması gereken konu, bu alanın sunucu tarafında hangi kanıta dayanarak kabul edildiğidir. Mevcut SQL doğrulaması yalnızca serbest anlatı metnindeki isim/başlık/fiil eşleşmesine dayanıyorsa bu yeterli değildir. İlk düzeltme mevcut alanı korumalı; sunucu doğrulanmış olay kanıtı bulamadığında ilgili öğrenme iddiasını kabul etmemelidir. Yeni kanıt alanı gerekirse, önce mevcut ne.v=2 alt sözleşmesinin sınırları incelenmeli; gerekiyorsa sürümlü ne alt sözleşmesi için ayrı tasarım ve onay alınmalıdır. GM_UPDATE_V4 üst seviye protokolü ve schema_version bu gerekçe olmadan değiştirilmemelidir.

## 10. Test matrisi

Aşağıdaki testler mevcut REPRO kontrollerini güvenli davranış beklentisine dönüştürmelidir. İlk aşamada kusuru yeniden üreten testlerin kırmızı olması beklenen sonuçtur; düzeltme sonrasında aynı testin güvenli davranışı doğrulaması gerekir.

### 10.1 Sahne mevcudiyeti

| Senaryo | Beklenen davranış |
|---|---|
| NPC yalnızca sahne metninde anılıyor | Katılımcı listesine eklenmez |
| NPC'nin genel konumu şehirle eşleşiyor | Katılımcı listesine eklenmez; isterse yalnız adaydır |
| NPC adı başka bir kelimenin parçası olarak geçiyor | Yanlış eşleşme oluşmaz |
| NPC açık present işaretine sahip ama işaret eski sahneye ait | Katılımcı sayılmaz |
| Açık present işaretinin kaynağı ve geçerliliği bilinmiyor | Fail-closed; katılımcı sayılmaz |
| NPC geçerli savaş sırasındadır | Oda ve karşılaşma doğrulanırsa katılımcı sayılır |
| Savaş sona ermiş ama eski combat order kalmıştır | NPC katılımcı sayılmaz |
| NPC doğrudan konuşmanın alıcısıdır | Teslim edilmiş olay ve doğru oda/tur kanıtlanırsa seçilir |
| Dokuz kesin sahne NPC'si vardır | Sekiz sınırı sessiz veri kaybına dönüşmez; görünür hata/eksiklik raporu çıkar |
| Aynı NPC iki kaynakta görünür | Tek kimlik olarak tek kez eklenir |

### 10.2 Bilgi edinme

| Senaryo | Beklenen davranış |
|---|---|
| NPC'nin adı ve ipucu adı anlatıda geçer | Kanıt yoksa bilgi eklenmez |
| NPC adı, ipucu adı ve öğrenme fiili ayrı cümlelerde geçer | Bilgi eklenmez |
| NPC sahnede değildir ama oyuncular onun hakkında konuşur | NPC bilgi edinmez |
| NPC sahnededir ama özel fısıltının alıcısı değildir | NPC bilgi edinmez |
| Mesaj NPC'ye doğrudan teslim edilmiştir | Fact_ref ve event kaynağı doğrulanırsa bilgi edinir |
| NPC olayı görmüştür ama gizli ayrıntıyı görememiştir | Yalnızca algılayabildiği bilgiye erişir |
| NPC bir söylenti duymuştur | Söylenti olarak kaydedilir; doğrulanmış gerçek olmaz |
| NPC olay hakkında yanlış yorum yapmıştır | Yorum ayrı kalır; nesnel olgu değiştirilmez |
| Aynı bilgi edinme olayı tekrar gönderilir | İkinci kalıcı kayıt oluşmaz |
| Bilinen referans bütçe nedeniyle aktarım dışında kalır | Bilinen kayıt silinmez veya bilinmeyen diye işaretlenmez |

### 10.3 Çok oyunculu katkı ve aktarım

- Üç oyuncunun üç hamlesi de oyuncu kimliği, içerik ve tur numarasıyla çıktı paketinde bulunmalı.
- Birbiriyle çelişen iki hamle başarıyla gerçekleşmiş gibi birleştirilmemeli.
- Önizleme ile kopyalanan paket aynı kaynak snapshot üzerinden oluşturulmalı; farklı içerik varsa fark kullanıcıya gösterilmeli.
- Bütçeden çıkarılan her kritik bağlam alanı görünür eksiklik kaydı oluşturmalı.
- İki ayrı sekmeden farklı sahne snapshot'ı çekmek birbirinin mevcudiyetini değiştirmemeli.

### 10.4 İşlem güvenliği

- Mekanik güncelleme başarılı ve anlatı işlemi başarısız olduğunda arayüz iki durumu ayrı göstermeli.
- Kullanıcıya mekanik işlemin tekrar uygulanmaması gerektiği açık olmalı.
- Aynı request_id/receipt yeniden işlendiğinde mekanik değişiklik iki kez uygulanmamalı.
- Anlatı kaydı başarısız diye geçerli mekanik sonuç geri alınmamalı; mevcut sözleşme ve transaction davranışı doğrulanmalı.

## 11. Uygulama sırası

### Adım 0 — Veri kökeni envanteri

Kod değişikliği yapmadan:
1. in_scene, is_present, present ve scene_presence alanlarını yazan tüm fonksiyonları bul.
2. Bu alanları temizleyen veya sahne geçişinde geçersiz kılan fonksiyonları bul.
3. NPC konum alanlarının semantiğini belirle: şehir, bina, oda veya sahne?
4. Combat order'ın oda ve karşılaşma yaşam döngüsünü incele.
5. A16.32 kaynağında dnd_get_narrative_context_v1 ve dnd_apply_gm_update_v4 davranışları okundu; canlı Supabase tanımlarıyla aynı olup olmadığı doğrulanmalı.
6. V4 parser ve izin verilen güncelleme alanlarını belgele; mevcut ne.v=2 sözleşmesini koru.
7. Kaynakların commit/SHA kimliklerini ve canlı dağıtım durumunu birbirinden ayır.

Bu adım bitmeden boolean mevcudiyet alanlarına güvenilir kaynak muamelesi yapılmamalı.

### Adım 1 — Sahne seçimi güvenli düzeltmesi

- Serbest sahne metni isim eşleşmesini kaldır.
- Serbest sahne metni konum eşleşmesini kaldır.
- Yalnızca oda/karşılaşma ve güncel sahne kaydıyla doğrulanmış kaynakları kullan.
- Kaynağı bilinmeyen mevcudiyetleri güvenilir katılımcı olarak seçme.
- Sekiz NPC sınırını ve atlanan katılımcıları görünür yap.
- Mevcut V4 şemasını değiştirme.

### Adım 2 — Bilgi edinimini fail-closed yap

- Serbest anlatı metni üzerinden bilgi eklemeyi kapat veya güvenilir kanıtı olmayan iddiaları reddet.
- Mevcut sistemde yapılandırılmış ve doğrulanabilir bir öğrenme olayı kaynağı varsa bunu belgeleyip test et.
- Güvenilir kaynak yoksa bilgi güncellemesini insan/GM onayına bırak.
- Mevcut bilgileri koru; bağlam kısaltması yüzünden bilgi kaydı değiştirme.

Bu adımda SQL değişmesi gerekiyorsa önce migration'ın gerçek kaynağı ve canlı şema doğrulanmalı, izole veritabanında test edilmeli ve ayrı açık onay alınmalı.

### Adım 3 — Anlatı Yönetmeni A/B

Sahne mevcudiyeti ve bilgi güvenliği davranışları sabitlendikten sonra aynı V4 paketleriyle A16.33.5 ve A16.33.6 anlatımları kör karşılaştırılmalı. Yalnızca daha güzel görünen metin değil, kritik hata sayısı ve oyuncu iradesi ihlali de ölçülmeli.

### Adım 4 — NPC karakter ve duygusal süreklilik

Bu tasarımın dışındaki bir sonraki aşamadır. Önce mevcut NPC profili ve son tepki alanlarının gerçekten nasıl saklandığı doğrulanmalı. Olayın kendisi, tanıklar, NPC'nin öğrendiği bilgi ve NPC'nin kişisel yorumu ayrı temsil edilmeli. Bu ayrımı karşılayamayan örnekler kanıtlanmadan yeni kalıcı alan eklenmemeli.

## 12. Değiştirilmeyecekler ve onay sınırı

Bu tasarım belgesi aşağıdakileri yapma yetkisi vermez:
- main dalını değiştirmek veya birleştirmek.
- Canlı HTML'yi değiştirmek.
- SQL migration çalıştırmak veya Supabase verisine yazmak.
- GM_UPDATE_V4 şemasını değiştirmek.
- Mekanik doğrulamayı gevşetmek.
- Büyü, harita veya mekân motorlarına müdahale etmek.

İlk uygulama ayrı araştırma dalında ve testlerle yapılmalı. SQL veya protokol değişikliği gerektiren her adım, neden gerektiği ve geriye dönük uyumluluk planıyla ayrıca sunulmalı.

## 13. İlk somut görev ve kabul ölçütü

**İlk teknik görev: NPC mevcudiyetinin veri kökenini doğrula ve seçimi yalnızca güncel yapılandırılmış kanıta bağla.**

İş sırası:
1. Mevcudiyet boolean'larının yazıldığı ve temizlendiği kod noktalarını bul.
2. Her alanın oda/sahne/turn kapsamını doğrula.
3. Sahnede yalnızca adı geçen ve yalnızca aynı şehirde bulunan NPC'lerin seçilmediğini doğrulayan testleri ekle.
4. Kaynağı doğrulanmayan veya eski olan mevcudiyet işaretlerinin seçilmediğini doğrula.
5. Aktif savaş katılımcılarının yalnızca güncel karşılaşma ve oda doğrulamasıyla seçildiğini test et.
6. Sekiz NPC sınırının sessiz veri kaybı yaratmadığını test et.
7. V4 şeması, SQL ve canlı uygulama değişmeden sonuç raporu sun.

**Kabul ölçütü:** Aynı sahne metni ve aynı konum için, sahnede bulunmayan NPC hiçbir durumda kesin katılımcı olarak seçilmemeli. Seçilen her NPC'nin mevcudiyet kaynağı ve geçerlilik kapsamı açıklanabilir olmalı. Kanıt bulunmadığında sistem güvenli biçimde seçmemeli ve belirsizliği görünür kılmalı.

Bu görev tamamlandıktan sonra bilgi edinme mekanizmasının güvenli biçimde kapatılması veya doğrulanmış olay kanıtına bağlanması için ayrı uygulama planı hazırlanmalı.

---

**Kamil'in nihai kararı:** Önce NPC'nin nerede bulunduğunu gerçekten bilelim. Sonra neyi bildiğini belirleyelim. Bundan sonra ona nasıl davranacağını ve nasıl konuşacağını öğretelim. Bu sırayı tersine çevirmek, güzel anlatımla birlikte yanlış bilgiyi de daha ikna edici hâle getirebilir.
