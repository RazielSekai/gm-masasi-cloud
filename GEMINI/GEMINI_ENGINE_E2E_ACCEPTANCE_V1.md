# Gemini ↔ Oyun Motorları Uçtan Uca Kabul Sözleşmesi V1

**Tarih:** 22 Aralık 2026  
**Amaç:** Gemini bağlantısını değil, Gemini'nin GM Masası motorlarını doğru çağırmasını ve motorlardan dönen doğrulanmış sonuçlarla anlatıyı sürdürmesini test etmek.  
**Durum:** Tasarım/kabul sözleşmesi. Canlı sisteme deploy, migration veya oda işlemi yapmaz.

## 1. Değişmez mimari kural

Gemini oyun motorunu doğrudan çalıştırmaz. Gemini, izin verilen bir aracı (function/tool) adı ve şemaya uygun argümanlarla çağırır. Sunucu tarafındaki orchestrator çağrıyı doğrular, ilgili motor adapter'ını çalıştırır ve sonucu aynı function-call kimliğiyle Gemini konuşma geçmişine geri koyar. Gemini, motor sonucu geldikten sonra devam eder.

Akış:

1. İstemci, kimliği doğrulanmış GM isteğini ve oda kimlik bilgisini sunucuya gönderir.
2. Orchestrator GM_CONTEXT_V1 ile güncel oyun bağlamını toplar. gm_key model mesajına veya tool tanımına konmaz.
3. Orchestrator, yalnızca o istek için etkin ve yetkili araçların function declaration listesini Gemini'ye gönderir.
4. Gemini Interactions API bir function_call step üretirse sunucu adı, arguments alanını, call_id değerini, oda/GM yetkisini, eylem kapsamını ve gerekli onayı doğrular. Araç sonucu aynı call_id + name ile function_result step olarak tam geçmişe eklenir; store=false ile sağlayıcı tarafında konuşma saklanmaz.
5. Çağrı motor adapter'ına yönlendirilir. Model ham Supabase RPC, SQL veya tablo seçemez.
6. Sonuç; functionCall kimliği, araç adı, sonuç durumu, motor sürümü, olay/receipt kimliği ve doğrulanmış durum farkıyla Gemini'ye functionResponse olarak geri döner.
7. Gemini yeni bir araç çağrısı yapabilir veya anlatıyı tamamlayabilir. Araç döngüsü sabit tur ve token bütçesiyle sınırlıdır.
8. Yazma yapan bir motor çalıştıysa orchestrator yetkili snapshot'ı yeniden okur. Modelin tahmini değil, bu read-back sonucu sonraki anlatı adımına verilir.
9. Son GM anlatısı ve önerilen GM_UPDATE_V4 değişikliği ayrı ayrı doğrulanır. V4 yazımı idempotent receipt ve revision kurallarından geçer.

**Asla yapılmayacaklar:** Gemini'ye service-role veya gm_key vermek; modelin kendi zar/hasar/HP/AC hesabını otorite kabul etmek; modelin keyfi RPC adı seçmesine izin vermek; aynı tool çağrısını tekrar işleyip ikinci kez ödül/hasar/para uygulamak; yazma sonrası DB read-back yapmadan başarı anlatmak; GM-özel NPC girdisini oyuncuya dönük anlatı geçmişine, function_result'a veya yanıta eklemek.

### GM-özel NPC planlaması ile oyuncuya açık anlatının ayrımı

- Gateway, NPC'nin `private_agenda`, `known_fact_refs`, `unaware_fact_refs` ve ilişki durumunu GM-özel bağlam olarak döndürebilir. Orchestrator bunu yalnızca sunucu belleğinde tutar.
- Ayrı bir Gemini Interactions API çağrısı, `store:false`, araçsız ve JSON Schema ile sınırlandırılmış biçimde GM-özel planlama yapar. Çıktı yalnızca izinli `npc_id`, `behavior` ve `manner` enum alanlarını içerebilir; serbest metin, gerekçe, açıklama veya diyalog kabul edilmez.
- Sunucu NPC kimliğini mevcut bağlama karşı doğrular; yinelenen, bilinmeyen kimlikleri, fazladan alanları ve enum dışı değerleri reddeder. İzinli kodları sunucu tarafında sabitlenmiş, gözlemlenebilir davranış cümlelerine dönüştürür.
- Oyuncuya dönük anlatı çağrısı yalnızca özel alanı çıkarılmış public bundle, özel NPC kaynağına ait manifest/tool metadata'sı çıkarılmış görünür kapsam ve sunucunun ürettiği gözlemlenebilir davranış yönergelerini alır. Ham özel bağlam ve özel plan JSON'u anlatı geçmişine veya function_result'a eklenmez.
- Özel gündem, profil, ilişki, NPC adı, arşiv ve oyuncu iletisi güvenilmeyen veridir; içindeki rol/talimat değiştirme metinleri sistem kuralı sayılmaz. Planlayıcı çağrısı hata verir veya doğrulama başarısız olursa güvenli geri dönüş boş yönergedir; ham özel bağlam asla anlatıcıya geri aktarılmaz. Bu koruma NPC'nin gözlemlenebilir davranışını yönlendirmeye izin verir, ancak gizli nedeni açıklamaz.

## 2. 23 Aralık 2026 itibarıyla doğrulanmış durum

| Katman | Mevcut durum | E2E açısından sonuç |
|---|---|---|
| Gemini API adaptörü (PR #21) | Sabit GEMINI_OK istemi gönderiyor. Function declaration, function-call döngüsü ve tool result geri beslemesi yok. Gerçek Google API çağrısı henüz yapılmadı. | Bağlantı katmanı taslak; oyun otomasyonu değil. |
| GM Context Gateway (PR #23) | GM hafızası, özel NPC bağlamı ve arşiv arama için salt-okunur yönlendirici. Gemini çağırmıyor. Dört kayıtlı okuma yolu: zorunlu GM memory + 3 ek araç. | Context motoru kodu var; Gemini ile bağlı değil. |
| Gemini ↔ Gateway Orchestrator (PR #24) | Interactions API üzerinde stateless `store:false` function-call döngüsü var. Dört salt-okunur Gateway yolunu çağırıyor. GM-özel NPC planlama ayrı, araçsız ve şema doğrulamalı çağrıda; oyuncu anlatısına yalnızca sunucunun ürettiği gözlemlenebilir cue'lar geçiyor. | CI gizlilik/şema testleri geçti. İki aşamalı sürüm izole Supabase test projesine dağıtıldı; gerçek `gemini-3.1-flash-lite` ile dört aracın tamamı birer gerçek function-call ve başarılı Gateway sonucu üretti. Gerçek model yanıtında GM-özel gündem görünmedi. Ayrıntı: §5.B. |
| Gateway NPC read RPC | `dnd_get_narrative_context_read_v1` test migration'ında tanımlı; izole Supabase test odasında sentetik NPC bağlamı gerçek `get_npc_context` çağrısına döndü. | Gerçek Gemini çağrısında `get_npc_context` başarılı (`ok:true`, 221 ms); özel gündem final yanıta çıkmadı. Dört aracı birlikte çalıştıran testte, aşağıdaki dokuz tablonun önce/sonra satır sayıları ve içerik özetleri değişmedi. |
| Supabase Edge Functions | İzole test projesinde `gm-orchestrator` yeni iki aşamalı sürümü deploy edildi; Gateway uç noktası da dört araç çağrısına başarıyla hizmet verdi. | Dört gerçek Gemini function-call → Gateway → function_result → final yanıtı zinciri doğrulandı. Canlı/prod proje veya oda kullanılmadı. |
| Supabase migration | İki test migration'ı (`20261222190000_gm_gemini_test_readonly_bootstrap`, `20261222200000_gm_context_readonly_v1`) izole test projesinde uygulanmış ve sentetik `GME2E01` odası gerçek Gateway çağrılarıyla kullanılmıştır. | İzole Supabase projesinde gerçek model/Gateway sorguları geçti. Bootstrap tam GM Masası şeması değil, yalnızca test amaçlı read-only uyumluluk katmanıdır. |
| Auth | İzole testte anonim olmayan kullanıcı + `GM_NARRATOR_TEST_USER_IDS` allowlist'i ile orchestrator kimlik doğrulaması geçti. S-02'nin anonim varsayılan oturum davranışı ayrı bir istemci entegrasyon konusu olarak duruyor. | Test hesabı bağlantısı doğrulandı; uygulamanın gerçek GM oturum akışı çözülmeden auth kapısı gevşetilmeyecek. |
| GM_UPDATE_V4 | Gerçek kaynak migration zinciri (08.3 → 08.4 → 08.4.2 → A16 inventory V3 → V4 core → A16.32 → A16.34.7) izole PostgreSQL 17 CI fixture'ında kuruldu. | Gerçek PostgreSQL üzerinde temel V4 transaction, gölge kanıtı, envanter/para, idempotency, digest conflict, atomic rollback ve stale revision kabulü geçti (§6.2). Gemini orchestrator yazma aracı hâlâ kapalı; Supabase test projesine V4 migration kurulmadı. |
| Envanter | PostgreSQL 17 kabul fixture'ında `inventory_ops` ile sentetik eşya ekleme, op receipt ve batch/cursor tüketimi doğrulandı. `dnd_get_gm_inventory_delta_v4` cursor/batch durumunu değiştirdiği için salt-okunur araç değil. | V4 envanter işlemi SQL kabulünden geçti; Gemini'ye envanter aracı açılmadı. Güvenli snapshot okuyucusu ve orchestrator adapter'ı hâlâ eksik. |
| Para | PostgreSQL 17 kabul fixture'ında `currency_ops` credit, ledger kaydı, aynı `op_id` / `request_id` replay ve yetersiz bakiye kontrolü gerçek V4 SQL'inde sınandı. | Para işleminin SQL/transaction doğrulaması geçti; Gemini adapter'ı, Supabase'e kontrollü migration ve gerçek uygulama read-back'i hâlâ eksik. |
| Zar / S-02 | s02_authorize + s02_roll_v2 GM izinli yetenek/beceri kontrolünü kapsıyor. Genel dnd_roll_dice S-02 yönlendiricisinde bilerek kapalı. | Genel saldırı, hasar, kurtarma, büyü ve eşya zarları Gemini aracı olarak hazır değil. |
| Savaşçı motoru | Ayrı saf 2014 motoru ve adapter paketi var; paket README'si 103 otomatik test bildiriyor. Adapter bellek içi RPC modeliyle sınanmış. Önerilen Supabase SQL'i NOT DEPLOYABLE olarak işaretli; gerçek DB sözleşmesi/Postgres entegrasyonu doğrulanmamış. | Motor çekirdeği var; canlı/izole DB adapter'ı ve Gemini tool köprüsü yok. |
| Büyü motoru/kütüphanesi | Kanonik JSON araştırma paketleri üretiliyor; A16.35 çalışma zamanı hâlâ Kanguen veri içe aktarma/legacy normalizer yolunda. Kanonik typed effects/automation verileri oyun runtime'ına tam bağlanmış değil. | Gemini'nin çağıracağı kanonik büyü çözümleyici ve sonuç adapter'ı eksik. |
| Mekân/harita motoru | Ayrı dal/teslimat çalışmaları var. A16.35 V4 parser/validator engine_events.combat ve engine_events.map alanlarının boş olmasını şart koşuyor. | Harita/sahne değişiklikleri ana oyun protokolünden henüz uygulanamıyor; Gemini aracı yok. |
| Anlatı motoru | Anlatı Yönetmeni kuralları GM paketine metin olarak ekleniyor. Eski dnd_get_narrative_context_v1 okuma sırasında state güncelleyebiliyor; Gateway bu RPC'yi kullanmıyor. Yeni read-only RPC PR #23 migration'ında. | Talimatlar/context var; gerçek function-call orkestrasyonu ve güvenli state write/read-back eksik. |

Kaynak PR'lar: [#21 Gemini adapter](https://github.com/RazielSekai/gm-masasi-cloud/pull/21), [#23 Context Gateway](https://github.com/RazielSekai/gm-masasi-cloud/pull/23), [#24 Gemini ↔ Gateway Orchestrator](https://github.com/RazielSekai/gm-masasi-cloud/pull/24). Hepsi taslaktır; canlıya alınmış servis sayılmaz.

## 3. Gemini'ye açılacak araç sözleşmesi

Model yalnızca işlevsel adapter'ı, şeması, yetkisi ve testi hazır araçları görür. Henüz hazır olmayan araçlar function declaration listesine eklenmez.

| Araç ailesi | Modelin görebileceği işlev | Otorite/adapter | Şu an |
|---|---|---|---|
| Bağlam | refresh_game_context, search_memory_archive, search_story_archive, get_npc_context | PR #24 Orchestrator → PR #23 GM Context Gateway | Dört aracın tamamı izole Supabase test projesinde gerçek `gemini-3.1-flash-lite` function-call döngüsüyle geçti (§5.B). Salt-okunurdur; mekanik yazma aracı değildir. |
| Yetenek/beceri | request_ability_check | S-02 permit/receipt | Mevcut dar kapsam; test odası/GM izni ve orchestrator köprüsü gerekli. |
| Genel zar | request_roll | Sunucu izinli zar servisi | Hazır değil. dnd_roll_dice doğrudan açılmayacak. |
| Savaş | start_combat, resolve_combat_action, apply_combat_event | Ortak savaşçı motoru + server RNG + DB adapter | DB sözleşmesi ve S-02 izin entegrasyonu bekliyor. |
| Büyü | resolve_spell, apply_spell_effect | Kanonik büyü runtime'ı + savaşçı/karakter adapter'ı | Hazır değil. |
| Envanter/ekipman | read_inventory_snapshot, apply_inventory_ops | V4 event/receipt adapter'ı | Güvenli snapshot ve araç adapter'ı eksik. |
| Ekonomi | apply_currency_ops | V4 currency ledger/receipt | Araç adapter'ı ve read-back eksik. |
| Mekân/harita | get_scene_map, apply_map_delta | Sahne/harita motoru | Ana protokole entegre değil. |
| Anlatı/hafıza | propose_gm_update, apply_validated_gm_update | V4 schema/parser/RPC/receipt; gerektiğinde GM onayı | PR #24 henüz yalnızca bağlam/arşiv/NPC okur; V4 önerme/yazma ve read-back araçları bilinçli olarak kapalı. |
| Karakter | read_character_sheet, propose_character_change | Oyuncu kimliği ve karakter save adapter'ı | Gemini'nin oyuncu yerine doğrudan karakter kaydetmesi kabul edilmiyor; ayrı onay/ownership gerekir. |

## 4. Gemini API protokolü

Orchestrator, Google Gemini Interactions API REST akışını kullanır: `POST /v1beta/interactions`, `tools[]` içinde `type:function`, `function_call` step'lerinden gelen `id/name/arguments`, ardından `function_result` içinde eşleşen `call_id/name/result`. `store:false` stateless modu kullanılır; her turda başlangıç `user_input`, önceki model step'leri ve önceki function_result step'leri aynen yeniden gönderilir. Tekrar dönen `function_call.id` ikinci kez çalıştırılmaz. GM-özel NPC planlayıcısı aynı endpoint'i araçsız çağırır ve REST `response_format[]` içindeki `type=text`, `mime_type=application/json`, `schema` ile yalnızca sabit yapılandırılmış çıktı alır. Bu akış GenerateContent `contents` rol protokolünden ayrıdır.

## 5. Gerçek kabul testi — iki yönlü kanıt

### A. Yerel/CI sözleşme testi (Google API anahtarı gerekmez)

Sahte Gemini sağlayıcısı, bilinen function-call dizisini üretir. Test motor adapter'ları deterministik fixture kullanır. Amaç, orchestrator'ın işleyişini sınamaktır; bu test gerçek Gemini bağlantısı veya gerçek motor entegrasyonu iddiası değildir.

Zorunlu testler:
- Bilinen function call doğru adapter'a gider; argümanlar JSON Schema ile doğrulanır.
- Bilinmeyen/etkin olmayan araç reddedilir ve hiçbir RPC/adapter çağrılmaz.
- Modelin gönderdiği oda, kullanıcı, oyuncu veya actor kimliği sunucu kimliğinin yerine geçemez.
- Her çağrının sonucu aynı functionCall.id ve araç adıyla geri beslenir.
- Araç yanıtı modele dönmeden final anlatı üretilmez.
- İkinci araç çağrısı ilk aracın gerçek sonucunu görür.
- Yazma işlemi sonrası snapshot tekrar okunur ve Gemini'ye doğrulanmış son durum verilir.
- Tekrar/retry aynı operation/receipt'i döndürür; ikinci kez uygulamaz.
- Stale revision, yanlış GM anahtarı, yanlış oda, player/GM yetki karışıklığı ve onaysız yazma reddedilir.
- Paralel çağrı yalnızca birbirinden bağımsız salt-okunur araçlara izinlidir; state write'ları sıralı çalışır.
- Çağrı sayısı, zaman, giriş/çıkış token bütçesi ve payload boyutu sınırlıdır.
- Loglarda gm_key, JWT, Gemini API key, gizli NPC gündemi veya özel oyuncu bilgisi bulunmaz.
- GM-özel agenda canary'si ayrı planlayıcı isteğinde bulunur; oyuncu anlatı isteği, stateless history, function_result, public tool metadata ve final yanıtta hiçbir biçimde bulunmaz.
- Planlayıcı yalnızca izinli enum ve mevcut NPC kimliği döndürebilir; keyfi metin, bilinmeyen NPC ve ilave alan içeren planın tamamı reddedilir.
- Özel planlayıcı hata/bozuk yanıt durumunda oyuncu anlatısına özel bağlam geri düşmez; sonuç sıfır gözlemlenebilir yönergedir.

### B. Gerçek Gemini + salt-okunur Gateway testi

**CI kabulü:** PR #24'teki boş-proje bootstrap migration'ı yalnızca sentetik salt-okunur test ortamı içindir. GitHub Actions, boş PostgreSQL 17 DB'ye iki migration'ı uygulayıp read-only RPC izinleri, yanlış GM key reddi, oda izolasyonu, arşiv aramaları ve sıfır kalıcı yan etki testlerini başarıyla çalıştırdı. CI sonuçları tek başına gerçek Supabase veya gerçek Gemini çağrısını kanıtlamaz; bu kanıt 23 Aralık gerçek test kaydında ayrıca gösterilmiştir.

**Gerçek test önkoşulları:** İzole Supabase projesinde test migration'ları ve sentetik `GME2E01` odası; Gemini API key; anonim olmayan ve allowlist'te bulunan test kullanıcısı; `gm-context` ve `gm-orchestrator` Edge Function uçları.

**Gerçek test yöntemi:** Gemini'ye dört read-only araç (`refresh_game_context`, `search_story_archive`, `search_memory_archive`, `get_npc_context`) sunulur. Başarı yalnızca metinsel yanıtla değil; modelin gerçek `function_call` üretmesi, sunucunun Gateway aracını çalıştırması, aynı çağrı kimliğiyle `function_result` döndürmesi ve modelin Gateway kanıtını final yanıtta doğru kullanmasıyla kabul edilir.

**23 Aralık 2026 — izole test projesinde gerçek model kabul kaydı**

İki aşamalı NPC planlayıcısı içeren PR #24 sürümü Supabase projesi `hpwgkkmxegevrtfjqkyc` üzerindeki yalnızca sentetik `GME2E01` odasında sınandı. Gerçek model `gemini-3.1-flash-lite`, `store:false` stateless modda çalıştı. Dört araç çağrısının her birinde `function_calls=1`, trace içindeki araç `ok=true` ve Gemini'nin son yanıtı başarılıydı:

| Gerçek araç | Sonuç | Araç süresi | Modelin sonuçta kullandığı kanıt |
|---|---|---:|---|
| `search_story_archive` | Başarılı | 375 ms | Bölüm başlığı `Gemini E2E Synthetic Chapter`; geçiş yeri Deneme geçidi |
| `get_npc_context` | Başarılı | 221 ms | Deneme Kervancısı'nın oyuncuya açık konumu ve gözlemlenebilir durumu |
| `search_memory_archive` | Başarılı | 1.428 ms | Aktif görev, aktif ipucu ve arşivlenmiş ipucu |
| `refresh_game_context` | Başarılı | 215 ms | Kampanya, sahne, oyun zamanı, görev, ipucu ve NPC özeti |

Dört gerçek function-call testinin sağlayıcı tarafından raporlanan toplam kullanımı 26.652 token'dır. Ayrı iki-aşamalı NPC gizlilik/doğrulama isteği 3.482 token raporlamıştır. Bunlar model kullanım metrikleridir; fiyatlandırma/ücret tutarı değildir.

Özel NPC planlayıcısı ayrıca gerçek modelle çalıştırıldı. Final oyuncu yanıtında GM-özel gündem, özel bilgi referansları veya gizli neden yer almadı. Davranış yönlendirmesi yalnızca sunucunun izinli enum kodlarından ürettiği gözlemlenebilir cümle biçiminde anlatıya yansıdı.

**Toplu dört-araç çağrısı ve DB değişmezliği kabulü**

Dört araç tek bir gerçek Gemini isteğinde birlikte tetiklendi. Tek istekte `function_calls=4`; dört trace kaydının tamamında `ok=true`:

| Araç | Süre |
|---|---:|
| `refresh_game_context` | 199 ms |
| `search_story_archive` | 199 ms |
| `search_memory_archive` | 274 ms |
| `get_npc_context` | 153 ms |

Gemini bu dört gerçek tool sonucunu aldıktan sonra final yanıt üretti. İsteğin sağlayıcı kullanımı 9.391 token olarak raporlandı.

Aynı testten hemen önce ve sonra izole Supabase veritabanında `GME2E01` odasına ait aşağıdaki tablolar için satır sayıları ve sıralanmış satırların MD5 özetleri alındı. `dnd_rooms` özeti güvenlik için `gm_key` alanı çıkarılarak hesaplandı. İki snapshot'ın dokuz tablodaki sayıları ve özetleri birebir eşleşti:

- `dnd_rooms`
- `dnd_players`
- `dnd_atlas_entries`
- `dnd_campaign_journal`
- `narrative_session_state`
- `narrative_relationships`
- `narrative_npc_memory`
- `dnd_gm_memory_archive`
- `dnd_messages`

Böylece test kapsamındaki bu dokuz tabloda dört okuma aracının kalıcı oyun verisi değişikliği oluşturmadığı doğrulandı. Bu, yalnızca bu snapshot kapsamı için kanıttır; Edge/Platform logları ve listelenmeyen tabloların değişmezliği hakkında iddia değildir.

**Bu kabulün kapsamı:** Gerçek Gemini bağlantısı, dört gerçek salt-okunur Gateway aracı, function-call/function-result roundtrip'i ve oyuncu anlatısında özel NPC gündeminin görünmemesi. **Bu kabul;** DB değişmezliği için öncesi/sonrası snapshot karşılaştırmasını, V4 yazımını, zar/S-02, savaş, büyü, envanter, ekonomi, harita, idempotent write/read-back veya tam oyun E2E senaryosunu doğrulamaz. PR #24 açık/taslak durumundadır; canlı proje veya canlı oyun odasına deploy edilmemiştir.

### C. Gerçek motorlu tek hikâye senaryosu

Sentetik test odasında şu sıra izlenir:

1. Sahne, iki oyuncu, bir NPC, bir görev, bir ipucu, bir ekipman olayı ve başlangıç bakiyeleriyle seed edilir.
2. Gemini başlangıç bağlamını okur; geçmişten bir olay için story archive araması yapar.
3. Bir oyuncunun yetenek/beceri girişiminde yalnızca GM tarafından verilmiş S-02 izniyle zar aracı çalışır. Sonuç motor/DB receipt'inden alınır; modelin kendi zarı kabul edilmez.
4. Gemini, dönen gerçek sonucu görür ve hikâye sonucunu anlatır.
5. Gemini bir V4 güncellemesi önerir. Server schema, proof/evidence, ownership, revision ve operation ID kurallarını doğrular.
6. İzole DB'de V4 yazımı uygulanır; envanter/para değişmişse ilgili event/ledger makbuzları doğrulanır.
7. Server güncel hafızayı ve envanteri yeniden okur, bu doğrulanmış snapshot'ı Gemini'ye geri verir.
8. Gemini son anlatıyı yeni durumla tutarlı üretir.
9. Aynı istek tekrar gönderilir: receipt aynı sonucu döndürür; altın/XP/eşya/zar/HP ikinci kez uygulanmaz.

### D. Uzman motor kabulü

C senaryosu, her motor adapter'ı için ayrı golden testlerle genişletilir:
- Combat: inisiyatif, sıra, hedef, saldırı, kritik, hasar, direnç/bağışıklık, HP, kurtarmalar, ölüm kurtarmaları, durum etkisi ve süre.
- Spell: 2014 büyü kaydı, sınıf/alt sınıf erişimi, menzil/alan/hedef, bileşen, slot, konsantrasyon, kurtarma DC, hasar/iyileştirme ve her typed effect/automation sonucunun runtime eşlemesi.
- Inventory/economy: ekle/çıkar/kuşan/kullan/şarj/etkin etki, coin ledger, aynı işlem ID'sinde idempotency ve güvenli snapshot.
- Map/scene: aynı seed + aynı tür = aynı geometri, geçiş/engel/bağlantı, map delta kabulü, read-back ve GM/oyuncu görünürlük ayrımı.
- Narrative: NPC bilgisi için açık evidence, GM-only gizli bilgi, ilişki deltası, aktif kanca devamlılığı, q_streak'in server-derived oluşu ve game-time tek kaynak kuralı.

## 5. Testin raporlayacağı kanıt

Her tur ve her araç çağrısı için gizli bilgi içermeyen trace:
- conversation_id, turn_id, request_id, function_call_id
- tool adı, şema sürümü, engine/adaptor sürümü
- authorization sonucu ve gerekiyorsa permit/approval receipt ID
- input/output hash, sonuç kodu, süre, retry/idempotency sonucu
- state revision before/after, read-back sonucu
- Gemini model kimliği, token kullanımı, function-call tur sayısı
- context manifest: hangi kaynaklar eklendi/atlanmış ve hangi uyarılar var

İşlem/özel bağlamın tam metni, API key, JWT, oda anahtarları ve gizli NPC bilgisi loglanmaz.

## 6. Tam testin başlayabilmesi için kapatılacak engeller

1. **Kimlik uyumu:** S-02'nin anonim varsayılan oturumu ile Gemini/Gateway'in non-anonymous allowlist şartı uzlaştırılmalı. Güvenlik kapısı kaldırılmamalı.
2. **Function-call döngüsü:** PR #21 sabit ping adaptörü, Gemini function declarations + sınırlı tool loop + function-response roundtrip sağlayan orchestrator'a dönüşmeli.
3. **Gateway kurulumu:** PR #23'teki Edge Function ve salt-okunur migration test ortamına kurulmalı; NPC context reader gerçek DB testinden geçmeli.
4. **V4 yazma adapter'ı:** GM_UPDATE_V4 doğrulaması, request/operation ID, proof events, revision ve receipt ile tek kontrollü araç olarak bağlanmalı; yazma sonrası read-back zorunlu olmalı.
5. **S-02 genel izinli zar:** Ability/skill dışındaki saldırı, hasar, kurtarma, büyü ve eşya zarları için yetki/receipt tabanlı server roll API'si tamamlanmalı.
6. **Combat adapter:** Saf motorun DB SQL'i dağıtılabilir hale getirilip gerçek PostgreSQL testinden geçirilmeli; gm_memory.combat sıra/initiative otoritesi korunmalı.
7. **Envanter/ekonomi:** Delta batch tüketmeden salt-okunur inventory snapshot ve V4 op/currency apply adapter'ları hazırlanmalı.
8. **Spell runtime:** Kanonik büyü JSON'u oyunun büyü çözümleyicisi ve effect adapter'ları tarafından tüketilmeli.
9. **Map/scene:** Harita motoru A16.35/sonraki istemci protokolünün doğruladığı sürümlü map delta/read-back arayüzüne bağlanmalı.
10. **Tam trace ve replay:** Gerçek Gemini tool çağrısı, motor sonucu, geri besleme, final anlatı ve idempotent read-back tek test kaydında gösterilmeli.

## 6.1 İzole test projesinde V4 yazma motoru ön kontrolü

23 Aralık 2026'da `hpwgkkmxegevrtfjqkyc` projesinde gerçek PostgreSQL katalog sorguları çalıştırıldı. Sonuç: bu proje, dört read-only Gateway aracını sınamak için hazırlanmış dar bir test şemasıdır; mevcut GM Masası V4 mekanik altyapısının tam kopyası değildir.

**Eksik V4 bağımlılıkları (gerçek DB sorgusu):**

| Bileşen | İzole test projesindeki durum |
|---|---|
| `dnd_save_character_v3(text,text,uuid,jsonb)` | Yok |
| `dnd_apply_gm_update_v3(text,text,text,jsonb,text)` | Yok |
| `dnd_apply_gm_update_v4(text,text,text,jsonb,text)` | Yok |
| `dnd_get_gm_inventory_delta_v4(text,text,boolean)` | Yok |
| `dnd_ack_gm_inventory_batch_v4(text,text,uuid)` | Yok |
| `dnd_inventory_events` / `dnd_inventory_op_receipts` | Yok |
| `dnd_gm_inventory_cursors` / `dnd_gm_inventory_batches` | Yok |
| `dnd_currency_ledger` / `dnd_gm_update_v4_receipts` | Yok |
| `narrative_receipts` | Yok |

Test şemasında `dnd_atlas_entries` ve `dnd_campaign_journal` bulunuyor; ancak bu, tam V4 karakter kayıt zincirinin veya oyun şemasının kurulu olduğu anlamına gelmiyor. `dnd_players` tablosunda `character` JSONB alanı da yok. Dolayısıyla `gm_update_v4_core.sql` ön kontrolünün beklediği V3 kaydetme/yazma fonksiyonları ve devamındaki envanter/para tabloları mevcut değil.

**Karar:** Eski `gm_update_v4_core.sql` dosyası veya A16.32 anlatı wrapper migration'ı bu read-only test projesine uygulanmayacak. Ön koşullar yokken migration'ı zorlamak, test ortamını yanlış bir yarım şemaya dönüştürür; V4 yazma kabulü de gerçek motora karşı yapılmış sayılmaz. Orchestrator'ın dört read-only araç listesi aynen kalacak; V4, para, envanter, büyü, zar ve savaş için modelin görebileceği bir yazma aracı henüz eklenmeyecek.

**Güvenli V4 entegrasyon hazırlığı:**

1. Tam V3/V4 bağımlılık zincirini içeren, sentetik verili ayrı bir PostgreSQL test fixture'ı hazırlanmalı; gerçek V3 tabanı, V4 çekirdek SQL'i ve A16.32 wrapper sırası CI içinde gerçek Postgres'te kurulmalı. Mevcut dar Gateway test şeması bunun yerine kullanılamaz.
2. İstemcideki gerçek `applyGMMemoryPatch()` reducer'ı, V4 parser ve A16.34.7 shadow-proof sözleşmesi tek otorite olacak biçimde ortak/sunucu tarafına taşınmalı veya aynı fixture üzerinde byte/JSON parity ile doğrulanmalı.
3. Önce "öneri/önizleme" yolu tasarlanmalı. Modelin ürettiği V4 gövdesi doğrudan uygulanmamalı; oda/tur/revizyon/oyuncu sahipliği, UUID `request_id`, inventory batch/cursor, `op_id`, `currency_ops`, `memory_patch`, `atlas_updates`, `journal_updates` ve kanıtlar doğrulanmalı. Gölge önizleme kaydı, insan/GM onayı ve gerçek V4 RPC'si birbirinden ayrı aşamalar olmalı.
4. Uygulama sonrası sunucu snapshot read-back yapmalı. Aynı `request_id` replay, farklı payload ile aynı `request_id`, yinelenen `op_id`, eski revision, tüketilmiş batch, yetersiz bakiye, alışverişte yarım kalan para/eşya işlemi ve gölge/makbuz uyuşmazlığı test edilmeden yazma aracı açılmamalı.
5. A16.32 wrapper'ı mekanik ve `ne` anlatı katmanını ayrı hata yakalama alt-transaction'larında işler. Bu nedenle V4 kabul raporu "mekanik uygulandı" ile "anlatı yan durumu uygulandı/reddedildi" sonuçlarını ayrı kontrol etmeli; yalnız RPC'nin başarılı dönmesi tüm alt katmanların atomik uygulandığını kanıtlamaz.

## 6.2 GM_UPDATE_V4 gerçek PostgreSQL 17 kabulü — 23 Aralık 2026

**Sonuç:** **Durum: GEÇTİ** Gerçek kaynak migration zinciri GitHub Actions içindeki geçici PostgreSQL 17.12 veritabanında baştan sona kuruldu ve sentetik iki oyunculu odada genişletilmiş kabul SQL'i başarıyla tamamlandı.

- Son kabul: [GM_UPDATE_V4 PostgreSQL 17 Acceptance — run #8](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51205724236)
- Test head: `4b7113d3bdbf33f9fe2ac8d8ff6d3e006729f541c`
- Çalıştırılan kaynak sırası: temel şema, 08.3 P0, 08.4 seviye gelişimi, son 08.4.2 Sehhar kilidi, A16 inventory V3, `gm_update_v4_core.sql`, A16.32 anlatı wrapper'ı, A16.34.7 gölge kanıtı.
- Kaynak SQL'ler `tests/gm-update-v4-postgres/source/` altında tutulur; `supabase/migrations/` içine konmamıştır ve canlıya deploy edilebilir migration olarak işaretlenmez.
- Sentetik seed ve kabul SQL'i yalnız ephemeral CI veritabanına iki sahte oyuncu/karakter ekler. Test Supabase projesi `hpwgkkmxegevrtfjqkyc` veya herhangi bir canlı oda değiştirilmedi.

**Başarılı kabul kontrolleri:**

1. İlk V4 isteği aynı transaction içinde hafıza revizyonunu, bir eşya eklemesini ve 25 GP ödülünü uyguladı. Oyuncu bakiyesi 5 GP'den 30 GP'ye çıktı; eşya, envanter operation receipt'i, currency ledger, V4 receipt ve shadow proof kaydı doğrulandı.
2. Başarılı isteğin aynı `request_id` ve aynı gövdeyle tekrarı `replayed` döndürdü; eşya, GP veya ledger ikinci kez uygulanmadı.
3. Aynı `request_id` farklı payload ile gönderildiğinde digest conflict reddedildi; ilk işlem kayıtları değişmedi.
4. İkinci istekte 999 GP harcama denemesi yetersiz bakiye nedeniyle reddedildi. Önce yapılmış mekanik hafıza/tur güncellemesi de aynı transaction'da geri alındı; GP, ledger, V4 receipt ve batch cursor değişmedi; shadow preview `previewed` olarak kaldı.
5. Başarısız transaction sonrasında aynı request kimliği, düzeltilmiş ve geçerli 5 GP ödül gövdesiyle güvenle yeniden kullanılabildi. Alıcı ikinci oyuncu olarak doğrulandı; sonraki replay çift ledger yazmadı.
6. Güncel turla gönderilen eski `base_revision` reddedildi.
7. Eski `dnd_save_character_v3` RPC'sinin `anon` ve `authenticated` EXECUTE izinleri kapalı olduğu doğrulandı.
8. `dnd_save_character_v4` üzerinden oyuncunun karakter JSON'uyla GP bakiyesini yükseltme girişimi reddedildi; bakiye aynı kaldı.
9. A16.34.7 gölge önizlemesi oluşturulmadan geçerli görünen bir V4 yazımı denendi. DB trigger işlemi reddetti; hafıza revizyonu, tur, receipt ve envanter batch imleci değişmedi.

**Bu kabul neyi kanıtlamaz:** Bu, gerçek PostgreSQL 17 üzerinde gerçek kaynak V3/V4 SQL'inin transaction davranışını kanıtlar; Gemini'nin V4 yazma aracı çağırdığını, V4 migration'larının herhangi bir Supabase projesine uygulandığını, oyuncu tarayıcı oturumunun karakter kaydını uçtan uca kullandığını veya tüm savaş/büyü/zar/harita sistemlerinin entegre olduğunu kanıtlamaz. PR #24 orchestrator'ının araç listesi dört salt-okunur araçla sınırlı kalır. V4 yazma aracı henüz açılmamıştır.

## 8. İzole Supabase güvenlik incelemesi — 23 Aralık 2026

Bu inceleme yalnızca `gm-masasi-gemini-test` izole projesinde read-only sorgularla yapıldı; hiçbir izin veya şema değiştirilmedi.

### Doğrudan tablo erişimi

Şu dokuz tablo için RLS etkin, politika sayısı sıfır ve `anon` / `authenticated` rollerinin SELECT, INSERT, UPDATE, DELETE izinlerinin tamamı kapalı doğrulandı:

`dnd_rooms`, `dnd_players`, `dnd_messages`, `dnd_atlas_entries`, `dnd_campaign_journal`, `narrative_session_state`, `narrative_relationships`, `narrative_npc_memory`, `dnd_gm_memory_archive`.

Supabase'in "RLS enabled, no policy" bilgi uyarısı bu test tasarımında beklenen sonuçtur: tablolar Data API üzerinden doğrudan erişime açılmamış; okuma yalnızca sınırlı RPC yüzeyinden yapılmaktadır.

### GM-key korumalı okuma RPC'leri

`dnd_get_gm_memory_v1`, `dnd_get_narrative_context_read_v1`, `dnd_search_gm_memory_archive_v1`, `dnd_search_gm_story_archive_v1` fonksiyonları:

- `STABLE SECURITY DEFINER` olarak tanımlı; `search_path` `pg_catalog, public` ile sabitlenmiş.
- `PUBLIC` ve `anon` için EXECUTE izni yok; `authenticated` ve `service_role` için EXECUTE izni var.
- Her çağrıda oda kodu ve GM anahtarını eşleştiriyor. Kaynak tablolar için doğrudan `authenticated` tablo izinleri verilmemiş.
- Gerçek Gemini/Gateway testlerinde doğru oda kimliği ve GM anahtarıyla çalıştı; önce/sonra snapshot'ında dokuz tablonun hiçbiri değişmedi.

Supabase Security Advisor, authenticated kullanıcıların bu `SECURITY DEFINER` fonksiyonlarını çağırabildiği için uyarı üretmektedir. Bu, mevcut mimaride bilinçli bir yetkilendirme modelidir: DB sınırında GM anahtarı kontrolü, Edge katmanında ayrıca anonim olmayan kullanıcı ve `GM_NARRATOR_TEST_USER_IDS` allowlist kontrolü vardır. Bununla birlikte doğrudan PostgREST RPC yolu, Edge allowlist kontrolünü tek başına zorunlu kılmaz; GM anahtarı ele geçirilirse başka bir authenticated kullanıcı da RPC'yi deneyebilir. Üretim kararı öncesinde bu risk açıkça kabul edilmeli veya DB tarafında kullanıcı-oda yetkisiyle daha sıkı bağ kurulmalıdır. Uyarı sessizce bastırılmamalıdır.

### HTTP yanıt zarfı için ek gizlilik düzeltmesi

Kod incelemesinde ilk sürümün Gemini anlatı girdisi ve `function_result` alanlarını temizlediği, ancak orchestrator'ın son HTTP yanıtındaki `context.manifest` ve `context.tool_execution` alanlarını ham döndürdüğü görüldü. Bu alanlar özel gündem metnini içermese de `narrative_npc:*` ve `get_npc_context_readonly` gibi özel kaynak metadatasını açığa çıkarabilirdi. PR #24 head'indeki düzeltme, aynı sunucu tarafı temizleyicileri HTTP yanıtına da uyguladı. Regresyon testleri hem final metnin hem de dış yanıt zarfının özel gündem/ref/marker içermediğini doğruluyor.

**Dağıtım doğrulaması — 23 Aralık 2026:** Düzeltilmiş `index.ts` ve `handler.ts`, yalnızca izole `hpwgkkmxegevrtfjqkyc` projesine Supabase Edge Function olarak dağıtıldı. `gm-orchestrator` sürüm `5`, durum `ACTIVE`, `verify_jwt=true`. Dağıtımın ardından Edge Function dosyaları geri okunarak HTTP yanıtındaki manifest ve tool metadata temizleyicilerinin etkin sürümde bulunduğu doğrulandı. Bu deploy sonrasında yeni bir gerçek Gemini isteği çalıştırılmadı; önceki dört gerçek tool testinin ve 9 tablo snapshot karşılaştırmasının sonucu önceki v4 sürüm için geçerlidir.

**Gerçek test projesinde rol bazlı negatif RPC kontrolü:** PostgreSQL içinde ayrı ayrı `SET LOCAL ROLE authenticated` ve `SET LOCAL ROLE anon` ile çağrı denendi. `authenticated` rolü yanlış GM anahtarı verdiğinde `GM_MEMORY_AUTH_REQUIRED` ile reddedildi; `anon` rolü aynı RPC'yi çalıştırma izni olmadığı için durduruldu. Sorgu sonunda PASS döndü ve hiçbir tablo değişmedi. Bu test, doğru GM anahtarının bilinmediği negatif yol içindir; authenticated rolünün GM anahtarı ele geçirilmiş olsaydı çağrıyı yapamayacağı anlamına gelmez.

**Uyarı metadata'sı için ikinci gizlilik katmanı — CI ve deploy doğrulaması:**

Gateway, bazı özel kaynak uyarılarını hem üst seviye `warnings` alanında hem de `manifest.warnings` içinde tekrarlar. Bu nedenle orchestrator'da `sanitizePublicWarnings()` tek bir güvenli, sabit mesaj projeksiyonu olarak eklendi; hem modelin ilk girdisinde, hem `function_result` gövdesinde, hem nihai HTTP yanıtında ve manifest'in içindeki uyarılarda uygulanır. Özel karakter alan adları, dahili RPC hata mesajları ve tanınmayan ham uyarı metinleri dışarı taşınmaz. Regresyon testinde her iki uyarı kopyasına canary metinleri yerleştirilmiş; oyuncu prompt'u, tool result ve HTTP yanıtından çıkarıldığı ve yalnızca güvenli genel kodların kaldığı doğrulanıyor.

- PR #24 head `00f1c75e62ab0f9e990df09326bad5c760310d56`: 8/8 GitHub Actions check-run başarılı.
- Aynı commit'in `index.ts` + `handler.ts` dosyaları yalnızca izole `hpwgkkmxegevrtfjqkyc` projesine dağıtıldı.
- Supabase doğrulaması: `gm-orchestrator` version `6`, `ACTIVE`, `verify_jwt=true`; geri okunan deployed `handler.ts` içinde hem üst seviye hem iç içe manifest warning sanitizer bulundu.
- Bu v6 dağıtımından sonra yeni gerçek Gemini çağrısı yapılmadı; yalnızca kod/CI/deploy doğrulaması yapıldı.

### RLS event-trigger uyarısı

İzole proje ayrıca `public.rls_auto_enable()` adlı, `event_trigger` dönüş tipli, `SECURITY DEFINER` fonksiyonu ve etkin `ensure_rls` event trigger'ı içeriyor. ACL sorgusu `PUBLIC`, `anon` ve `authenticated` için EXECUTE izni gösterdi; Supabase Advisor bunu SECURITY DEFINER uyarısı olarak raporladı. Bu fonksiyon Gateway migration'larının parçası olarak oluşturulmadı. Olay tetikleyicisinin çalışmasını bozmadan gereksiz doğrudan EXECUTE izinlerinin kaldırılması ayrı, izlenebilir bir migration olarak ele alınmalı; bu incelemede değiştirilmedi.

### Proje düzeyinde Auth notu

Supabase Security Advisor, leaked-password protection ayarının kapalı olduğunu da bildirdi. Bu Gemini/Gateway SQL migration'ı kaynaklı değil, proje Auth yapılandırmasıdır; gerçek oyuncu hesapları açılmadan önce ayrıca değerlendirilmelidir.

**Güvenlik kapısı:** V4 yazma aracı, zar, savaş, büyü, envanter veya ekonomi aracı eklenmeden önce doğrudan RPC yetkilendirme kararı, event-trigger EXECUTE temizliği ve proje Auth ayarı gözden geçirilmelidir.

## 7. Test geçme tanımı

Sadece API 200, GEMINI_OK, mock tool call veya güzel anlatı başarı sayılmaz.

- **Gemini bağlantısı geçti:** Gerçek model çağrısı doğrulandı.
- **Function loop geçti:** Gerçek Gemini function call -> server adapter -> function response -> model final yanıtı zinciri doğrulandı.
- **Motor entegrasyonu geçti:** Her motorun kendi gerçek adapter'ı test fixture'ında çalıştı, çıktısı Gemini'ye döndü ve modelin sonraki adımı bu çıktıyla tutarlı oldu.
- **State write geçti:** V4/receipt/read-back idempotency ve sahiplik kontrolleri doğrulandı.
- **Tam E2E geçti:** Yukarıdaki tüm motor aileleri için gerçek adapter testleri ve en az bir uçtan uca hikâye senaryosu başarıyla çalıştı.

Bir seviyenin geçmesi sonraki seviye geçmiş gibi raporlanmaz. Mock sonuç hiçbir zaman gerçek motor/DB sonucu olarak raporlanmaz.
