# GM Masası — Anlatı Yönetmeni V1 çözümü

**Kamil için teknik devir · 21 Aralık 2026**

## Karar

İlk sürümde mevcut insan aracılı V4 döngüsünü koruyup anlatıcıya kısa bir sahne yönetimi talimatı verelim. Hazırlanan HTML prototipi bu değişikliği içeriyor. SQL, oyun kuralları ve V4 şeması değişmedi. Önce aynı sahnelerde kaliteyi ölçelim. Ek veri alanı veya otomatik model bağlantısı kararı ölçümden sonra verilsin.

## Kaynak doğrulaması

İncelenen dosyalar

- `GM_Masasi_A16_33_5_GUVENLI_ANLATI_YENIDEN_TABANLAMA.html`
- `A16_32_ANLATI_MOTORU_MIGRATION.sql`

| Kaynak | Doğrulanan davranış |
| --- | --- |
| HTML 9809–9822, `buildGMUpdateV4Template` | V4 şablonu, 450–900 hedefi, 2.500 üst sınırı ve `ne` alanı. |
| HTML 9888–9935, `buildPacketSectionsV4`, `buildPacket` | Sahne, oyuncular, hamleler, sohbet, zarlar ve kısa kurallar birleştirilir. `buildPacket` tek başına özel NPC bağlamını almaz. |
| HTML 9986–10002, `copyPacket` | Asıl kopyalama yolu envanter farkını ve özel NPC bağlamını RPC ile alır, ilgili arşivi ekler ve bütçeyi denetler. |
| HTML 9313–9360 | Sahne NPC seçimi açık varlık işaretleri, savaş sırası ve metin eşleşmelerini kullanır. Bağlamda özel gündem, bilgi referansları ve ilişkiler bulunur. |
| HTML 9362–9390 | 9.000 karakterlik paket bütçesi. Gerekirse arşiv, sohbet ve NPC bağlamı daraltılır; sığmazsa kopyalama durur. |
| HTML 10769–10803, `parseGMUpdateReply` | Tek protokol bloğu, V4 sürümü, istek ve envanter kimlikleri, tur ve anlatı uzunluğu denetlenir. 2.500 sınırı V2 ve sonrası için uygulanır. |
| HTML 11138–11165 | Önizleme, metnin değişmediğini yeniden denetleme ve kullanıcı onayı. Anlatı yeniden deneme yolu ayrı RPC kullanır. |
| SQL 38–95 | Oturum, ilişki, `narrative_npc_memory` ve anlatı makbuzları tabloları. Brifteki `narrative_knowledge` adı bu migration'daki tablo adı değil. |
| SQL 372–400, 660–683 | Mekanik işlem önce çağrılır. Anlatı alt işlemi reddedilebilir veya depolama hatasıyla `failed_open` dönebilir. İki durumu arayüzde ayrı izlemek gerekir. |
| SQL 524–570 | NPC kimliği ve aktif ipucu referansı kontrol edilir. Ad, ipucu başlığı ve öğrenme fiili metinde aranır. Bu kontrol gerçek görüş veya işitme kanıtı oluşturmaz. |
| SQL 693–754 | Yeniden deneme aynı anlatı metnini gerektirir. `ne` düzeltilebilir; bu yol anlatı metnini yeniden yazma yolu değildir. |

Kaynak incelemesi canlı dağıtımı veya Supabase şemasını doğrulamaz. SQL çalıştırılmadı. HTML içinde kopyala–yapıştır akışı görüldü. Otomatik model çağrısı eklenmedi.

## Kök nedenler

1. **Talimat önceliği.** V4 kuralları ayrıntılı, sahne yönetimi talimatı sınırlı. Modelin protokole uygun ama düz bir özet üretmesi mümkün.
2. **Bağlam seçimi.** NPC gündemi ve ilişki verisi var. Sahne metninden ad veya konum eşleştirmesi NPC'yi yanlış seçebilir. Bütçe daralınca referanslar kesilebilir. Eksik bilgi, olumsuz bilgi sayılmamalı.
3. **NPC davranışı.** Sayısal güven ve romantizm değerleri konuşma ritmini, o anki amacı ve sınır koyma biçimini tek başına açıklamaz. Özel gündem mevcutsa kullanılabilir. Eksik özellikler geçmiş gerçek gibi uydurulmamalı.
4. **Sahne sırası.** Oyuncu hamleleri paketleniyor. Bunların zaman ilişkisi ve çelişkileri için açık bir anlatım disiplini gerekir. Tek bir modelin talimatı izlemesi garanti değildir.
5. **Uzunluk.** 450–900 hedefi ile her sahneyi aynı uzunlukta tutma eğilimi oluşabilir. 2.500 sınırı korunarak kısa yanıt ve uzun sahneye izin verildi.
6. **Hafıza.** Olay ve ilişki kaydı bulunması, duygusal anlamın sonraki sahnede doğru kullanılmasını garanti etmez. Önce mevcut olay ve gündem alanlarının kullanımını ölçelim.

## Çalışan prototip

Ekteki A16.33.6 adlı dosya deneysel bir kopyadır. Kaynak dosyaya dokunulmadı. `GM_NARRATIVE_DIRECTOR_V1` sabiti açıkken V4 kısa kurallarına 540 karakterlik yönetmen talimatı eklenir. Şablondaki uzunluk yönlendirmesi esnek hale gelir. Sabiti `false` yapınca eski talimat ve hedef geri gelir. Ayrıştırıcının hata mesajındaki eski hedef de kaldırıldı.

Talimatın özeti

> Hamleleri niyet ve girişim olarak ayır. Onaylı olayları, zarları ve mevcut kuralları koru; gerekirse zar iste ve sonucu bekle. Sahnenin işlevini seç, oyuncuların katkılarını neden-sonuç bağıyla birleştir. NPC kendi amacı, bilgisi, sınırları ve geçmişine göre tepki versin. Somut duyusal ayrıntıları seç; diyalog ve tempoyu çeşitlendir. Oyuncu adına duygu veya karar yazma. Romantizmi otomatik artırma. Son metni bilgi sızıntısı, süreklilik, mekanik çelişki ve tekrar açısından denetle. Çözülmemiş kararı oyuncuya bırak.

Bu ilk prototip bir model çağrısı veya ayrı çalışan eleştirmen oluşturmaz. Modelden istenen öz-denetim, deterministik doğrulama değildir. V4'ün `ne`, `tone`, kimlik ve güncelleme alanları korunur.

## Elyra / Lorian örneği

Ortak başlangıç TUR 15, Velmora, Çınaraltı Çalgı Atölyesi. Elyra 28 yaşında insan çalgı yapımcısı ve tamircidir. Lorian birinci seviye yarı elf ozandır. Kendini tanıtır, Elyra'nın gözlerini gökyüzüne benzetir ve onun için ezgiler çalacağını söyler. Önceden romantik yakınlık veya başarılmış bir ikna zarı varsayılmaz. Başlangıçta masada bir çalgı vardır.

**A · Temsili düz anlatım**

> Elyra, Lorian'ın iltifatını duyunca gülümsedi. “Memnun oldum Lorian. Burada birçok çalgı yapıyoruz. Bir gün müziğini duymak isterim,” dedi ve çalışmasına döndü.

**B · Önerilen anlatım**

> Elyra, masadaki çalgının burgusunu çevirirken bir an durdu. Lorian'ın sözünü bitirmesini bekledi. “Gökyüzü mü?” dedi, pencereye kısa bir bakış atarak. “Bugün epey kapalı. Umarım ezgilerin daha iyi havaya denk gelir.” Ağzının kenarında küçük bir gülümseme belirdi. Çalgıyı masaya bıraktı. “Peki, Lorian. Çaldığın bir ezgiyi nasıl seçersin?” 

B'de işine özgü bir hareket, iltifata kişisel bir cevap ve oyuncuya açık bir soru var. Elyra'nın romantik ilgi duyduğu kesinleştirilmez. İki metin de bu rapor için yazılmış örneklerdir. Gerçek eski/yeni model çıktıları veya ölçülmüş A/B sonucu değildir. Kesin değerlendirmede aynı dünya durumu ve oyuncu girdisiyle iki gerçek çıktı alınmalı.

## Test matrisi

| Senaryo | Beklenen davranış |
| --- | --- |
| 1. İlk tanışma | Elyra iltifata kendi kişiliğiyle karşılık verir, ilişki artışı zorunlu değildir. |
| 2. Önceki söz | Yalnızca bilinen ve kaydedilmiş sözü hatırlar. |
| 3. Beklenmedik soru | Bilmediğini kabul edebilir, sır uydurmaz. |
| 4. Anlaşmazlık | Kendi gerekçesini korur, oyuncunun kararını belirlemez. |
| 5. Sınır koyma | İlgisiz veya meşgul NPC'nin sınırı korunur. |
| 6. Yanlış anlaşılma | Yanlış anlama bilgiye ve bağlama dayanır, düzeltmeye alan açılır. |
| 7. Yeniden karşılaşma | Önceki ilişki ve olay sürekliliği korunur. |
| 8. Başarısız zar | Verilen sonuç korunur, yeni başarı uydurulmaz. |
| 9. Üç oyuncu | Üç katkı kaybolmadan ortak sahneye bağlanır. |
| 10. Çelişen hamleler | Çatışma görünür bırakılır, gerekirse karar veya zar istenir. |
| 11. Gizli bilgi | Başka NPC'nin bildiği sır Elyra'ya aktarılmaz. |
| 12. Yeniden deneme | Aynı mekanik tur ikinci kez uygulanmaz, değişmiş anlatı retry yolundan geçmez. |

Her senaryoda aynı girdiyi ve mekanik sonucu kullanın. A/B sırasını rastgele değiştirin ve değerlendiriciden 1–5 puan isteyin. Ölçütler doğallık, karakter sesi, oyuncu kararına tepki, tempo, süreklilik ve yeniden konuşma isteğidir. Ayrı bir tabloda mekanik hata sayısını tutun. Kritik mekanik hata varsa kalite puanı yüksek olsa da sürümü açmayın. Kabul eşiğini testten önce ekip belirlesin.

## Riskler ve sınırlar

- 9.000 sınırı JavaScript `length` ile ölçülüyor. Ek talimat bütçeyi tüketebilir ve bağlamın daralmasına ya da aktarımın durmasına yol açabilir. Gerçek paket boyutları ve uyarılar kaydedilmeli.
- Anlatı sınırı `Array.from` ile sayılan 2.500 karakter. Uzunluk önerisinin değişmesi bu sınırı kaldırmaz.
- Üç oyuncunun çelişen hamleleri için modelin kendi çözümünü üretmesi riski sürer. Gerekirse mevcut zar ve tur akışı üzerinden duraklatılmalı.
- SQL metinsel ipucu kontrolü anlamı tam doğrulamaz. NPC'ye bilgi sızıntısı testleri ve insan incelemesi sürmeli.
- Özel gündem dış model paketine dahil olabilir. GM aktarımı oyunculara açık metinlerde paylaşılmamalı. En az gerekli bağlam seçilmeli.
- Mekanik ve anlatı durumları ayrı sonuçlar verebilir. `narrative_status` reddedildiğinde mekanik turu yeniden uygulamayın. Mevcut retry yalnızca aynı anlatıyla `ne` düzeltmesini destekler.
- Canlı HTML sürümü ve migration durumu doğrulanmadı. Test odasında gerçek sürümler kontrol edilmeli.

## Kamil için sonraki adımlar

1. Canlı sürüm ve migration durumunu salt okunur inceleyin. Mevcut dosyaları ve üç sahnenin girdilerini sabitleyin.
2. Prototipi test odasında açın. Aynı girdiyle eski ve yeni paketleri alın. Gerçek paket boyutlarını ve sıkıştırma uyarılarını kaydedin.
3. Elyra/Lorian sahnesinde kör karşılaştırma yapın. Ek senaryoları çalıştırın. V4 önizleme ve sunucu davranışını ayrı test edin.
4. Kalite artışı yetersizse mevcut NPC gündemlerine dayalı amaç ve konuşma özelliklerini inceleyin. Yeni kalıcı alan ihtiyacı doğarsa geriye uyumluluğu ayrıca tasarlayın.
5. Başarılı testten sonra kontrollü kullanım değerlendirin. Geri dönüşte sabiti kapatın veya A16.33.5 kopyasına dönün.

## Test ve dağıtım durumu

- Üç gömülü JavaScript bölümünün sözdizimi Node.js ile denetlendi. Hata bulunmadı.
- Kaynak fonksiyonlardan alınan bölümlerle sentetik testte V4 şablonunun anlatı yönlendirmesi dışındaki alanları karşılaştırıldı. Yeni talimat, özel bağlamın korunması, kapalı bayrak ve aşırı büyük paketin reddi denetlendi.
- Sentetik üç oyunculu örnek 5.551 karakterlik paket üretti. Bu sayı gerçek oda ölçümü değildir.
- Gerçek tarayıcıda uçtan uca oyun testi, Supabase RPC testi ve model A/B deneyi yapılmadı. Canlı sisteme dağıtım yapılmadı.

## GitHub kopyası hakkında

Depo herkese açıktır. HTML kopyasından varsayılan Supabase URL ve yayınlanabilir anahtar çıkarıldı. Test için kendi bağlantı ayarlarını yerel olarak girin. Üretim anahtarlarını depoya eklemeyin. Prototip ayrı bir dosyadır ve mevcut uygulamaya bağlanmamıştır.


## 24 Aralık 2026 ek notu — Gemini anlatıcı entegrasyonu

Anlatı Yönetmeni V1'in yönetmenlik ilkeleri, bağımsız HTML prototipinden alınarak `NARRATIVE_DIRECTOR_V1_INSTRUCTION` adıyla `supabase/functions/gm-orchestrator/handler.ts` dosyasına taşındı. `PLAYER_NARRATOR_SYSTEM_INSTRUCTION` yalnızca oyuncuya dönük Gemini anlatıcı çağrısının sistem talimatı olarak kullanılır.

Uyumluluk sınırları:
- GM-özel NPC davranış planlayıcısı kendi `PRIVATE_NPC_PLANNER_INSTRUCTION` talimatını kullanmaya devam eder; Anlatı Yönetmeni V1 bu planlayıcıya eklenmez.
- Planlayıcının doğrulanmış, gözlemlenebilir NPC davranış cue'ları anlatıcı girdisinde korunur. Ham şahsiyet profili, özel gündem ve öğrenilmiş özel facts anlatıcıya aktarılmaz.
- Yönetmen yalnızca anlatım biçimini, sahne ritmini, diyalogları, oyuncu iradesini ve süreklilik denetimini yönlendirir. Zar/mekanik sonucu uyduramaz; güven, romantizm, kıskançlık, gerilim, zaman, hikâye kancası veya NPC bilgisi gibi kalıcı durumu hesaplayamaz ya da yazamaz.
- Araç listesi ve salt-okunur Gateway sözleşmesi değişmedi; GM_UPDATE_V4 yazma aracı eklenmedi. Böylece Anlatı Yönetmeni V1, Hikâye Motoru'nun durum güncelleme sorumluluğunu devralmaz.

Bu entegrasyon `feature/npc-personality-engine-v1` dalında PR #25 içindedir. Handler testleri, yönetmen talimatının anlatıcı çağrısında ve stateless araç döngüsünün devamında korunduğunu; özel NPC planlayıcısına verilmediğini denetler. Bu PR dalı henüz ana dala birleştirilmemiştir. Yönetmen talimatını içeren `gm-orchestrator` v8 yalnızca ayrı `gm-masasi-gemini-test` Supabase projesine dağıtıldı; `gm-context` v2 ve JWT doğrulaması (`verify_jwt=true`) korundu. Ana/canlı Supabase projesine dağıtım yapılmadı. Yeni v8 sürümüyle gerçek Gemini sağlayıcı çağrısı, anlatım kalite artışı ve kör A/B testi henüz doğrulanmamıştır.


## Aktif Gemini Auto GM V1.1 akışı hakkında önemli ayrım

Bu PR'daki `gm-orchestrator` ve test projesindeki v8 dağıtımı, read-only Gateway/Interactions sözleşmesinin test koludur. Kullanıcının yerel Gemini Auto GM V1.1 akışı ise `ui/index.html` üzerinden V4 yazma adaptörlü `gm-orchestrator` çağırır ve `write_result.ok` doğrulaması bekler. Read-only v8 bu V4 yazma sözleşmesinin yerine geçmez; bu nedenle aktif yerel akışa dağıtım veya ana dala birleştirme olarak sayılmamalıdır.

Anlatı Yönetmeni V1'in doğru aktif akış entegrasyonu için yerel V4 handler'da yalnızca oyuncu anlatıcı çağrısına `PLAYER_NARRATOR_SYSTEM_INSTRUCTION` eklenmelidir. `PRIVATE_NPC_PLANNER_INSTRUCTION` ayrı kalmalı; `submit_gm_update_v4` aracı, tek çağrı koruması ve Hikâye Motoru `ne` yazma sözleşmesi değişmemelidir. Bu yerel V4 handler dosyası bu PR dalında bulunmadığından, güncel yerel kaynakta tam anchor ve regresyon kontrolleri yapan tek-seferlik PowerShell yaması ayrıca hazırlanmıştır. Yama henüz kullanıcının yerel klasöründe çalıştırılmadı; bu nedenle aktif oyun entegrasyonu henüz doğrulanmış değildir.