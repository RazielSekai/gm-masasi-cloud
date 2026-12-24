# NPC Şahsiyet Motoru V1

**Durum:** S-02'nin mevcut manuel anlatı akışına profil yazma/okuma ve prompt aktarımı bağlandı; PR taslak, canlıya dağıtılmadı. 
**Temel sözleşme:** NPC_PERSONALITY_PROFILE_V1  
**Hedef entegrasyon:** GM_UPDATE_V4 → Külliyat/GM hafızası → GM Context Gateway → GM-özel NPC planlayıcısı → Gemini anlatıcı.

## Amaç

Yeni ve hikâye açısından anlamlı bir NPC ilk kez kaydedildiğinde kalıcı bir şahsiyet profili oluşturmak. Profil her tur yeniden üretilmez. Sahne sırasındaki ruh hâli, mevcut amaç, oyuncularla ilişkiler ve geçici baskılar kalıcı şahsiyetten ayrı tutulur.

Motorun hedefi modele daha uzun biyografi veya her tur daha fazla bağlam göndermek değildir. Kalıcı profil bir kez saklanır; davranış planlayıcısı yalnızca gereken kısa yapılandırılmış alanları kullanır.

## Sorumluluklar

1. **Karakter taslağı:** S-02 GM_UPDATE_V4 talimatı, ilk önemli karşılaşmada doğrulanmış NPC facts/quotes ve sahne davranışından kısa şahsiyet taslağını üretir. Bu işlem aynı V4 yanıtındaki NPC upsert'iyle yapılır; ayrı bir uzun biyografi veya her tur ek model çağrısı yoktur.
2. **Doğrulama:** npc-personality.ts, sürümü, NPC kimliğini, enum değerlerini, uzunlukları, alanları ve kanıt listesini denetler. Hatalı veya başka NPC'ye ait profil davranış planlayıcısına verilmez.
3. **Kalıcı kayıt:** personality_profile_v1, NPC'nin memory.npcs[] kaydında GM-özel alan olarak tutulur. Mevcut V4 upsert birleştirmesi bilinmeyen NPC alanlarını korur; facts artımlı birleştirmesi değişmeden kalır.
4. **Gizlilik:** Gateway'in oyuncuya dönük collections.npcs projeksiyonu personality_profile_v1 alanını çıkarır. GM-özel narrative_context.profile.memory_profile içinde kalır ve yalnızca sunucu tarafı NPC planlayıcısına verilir.
5. **Davranış:** Orchestrator özel Gateway bağlamından profili doğrular ve kanıt notlarını atarak kısa bir projeksiyonla GM-özel planlayıcıya aktarır. Planlayıcı gözlemlenebilir davranış seçer; gizli gündem veya profil gerekçesini anlatıcıya vermez. S-02'nin metin aktarımı bu yapılandırılmış psikolojiyi her tur kopyalamaz.
6. **Anlatı:** Oyuncuya dönük Gemini yalnızca sunucunun doğruladığı davranış yönergesini görür. Ham profil, özel motivasyon ve gizli gündem anlatıcı geçmişine veya tool result'a eklenmez.

## Profilin sınırları

- **Kalıcı şahsiyet:** mizaç, ahlaki yönelim, sosyal strateji, çatışma biçimi, aldatma eğilimi, empati kapsamı, ana motivasyon, korkular, zaaflar, sınırlar ve konuşma ritmi.
- **Geçici durum:** anlık duygu, stres, sahne hedefi, mevcut baskı ve o turdaki tepki current_state / sahne bağlamında kalır.
- **İlişki:** güven, romantizm ve kıskançlık mevcut ilişki modelinde kalır; şahsiyet profilinin içine gömülmez.
- **Gizli gündem ve bilgiler:** private_agenda, known_fact_refs, unaware_fact_refs ayrı özel bağlamda kalır.
- **Kanıt:** evidence.observed doğrudan sahne/fact/quote gözlemlerini, evidence.inferred geçici çıkarımları, evidence.unknown bilinmeyen boyutları taşır. İlk karşılaşmada arka plan, geçmiş, yönelim, bağlılık veya gizli sır uydurulmaz.

## Oluşturma kuralı

Profil yalnızca adı ve kararlı npc_id kimliği bulunan, hikâye açısından anlamlı NPC'ler için oluşturulur: açıkça önemli/tekrar eden kişiler, düşmanlar/canavarlar veya sahnede bulunup doğrulanmış rol, fact ya da sözü olan kişiler. İsimsiz kalabalık ve tek kullanımlık dekoratif kişiler profil üretimine girmez.

İlk profil status provisional olur. established ancak zaman içinde birden fazla tutarlı kanıt biriktiğinde kullanılabilir. Var olan profil tekrar oluşturulmaz; günlük ruh hâli değişikliği şahsiyet değişikliği sayılmaz. Profil değişikliği ayrı, kanıtlı revizyon gerektirir.

## Davranış ilkeleri

- İyi, kötü, çıkarcı, merhametli, korkak, cesur, zalim, manipülatif veya çelişkili karakterler mümkündür; sistem bütün NPC'leri oyuncuya dost veya ahlaken iyi varsaymaz.
- Kötülük veya düşmanlık yalnızca ırk, sınıf, görünüş, hami, lanet ya da anlatı sıfatından çıkarılmaz.
- Aynı profile sahip NPC'ler bile mevcut hedef, ilişki, bilgi, risk ve sahne koşulları nedeniyle farklı tepki verebilir.
- Profil davranışı tek başına zorunlu kılmaz. Bir NPC'nin yalan söyleme eğilimi, her repliğinin yalan olması demek değildir.
- Oyuncu karakterinin duygu, karar, rıza veya eylemi NPC profili tarafından belirlenmez.

## Veri sözleşmesi

supabase/functions/_shared/NPC_PERSONALITY_PROFILE_V1.schema.json normatif JSON Schema'dır. Şema serbest biyografi yerine kısa enum kümeleri ve sınırlı metin alanları kullanır. Toplam kayıt küçük kalacak şekilde her alanın öğe ve karakter sınırları vardır.

## Mevcut S-02 akışında tamamlananlar

- Ortak NPC_PERSONALITY_PROFILE_V1 şeması, TypeScript doğrulayıcısı ve sınırlandırılmış planlayıcı projeksiyonu.
- GM_UPDATE_V4 talimatı, adı ve kararlı kimliği olan önemli NPC'nin ilk kaydında profili bir defa üretir; anonim kalabalığı ve her tur yeniden üretimi dışarıda bırakır.
- S-02'nin GM_UPDATE_V4 önizleme/birleştirme adımı profilin alanlarını, NPC kimliğini, enumları ve toplam 1.400 karakterlik JSON bütçesini doğrular. İlk profili korur; sonraki revizyonu yalnızca revision tam bir artmışsa, en az iki yeni ve tutarlı gözlem eklenmişse ve kalıcı eğilimde kanıta dayalı değişiklik varsa kabul eder. Yerleşmiş profil provisional durumuna döndürülemez. Profilli NPC kaydı silinemez.
- S-02'nin kullandığı dnd_get_narrative_context_v1 GM-özel RPC'si, NPC'nin kayıtlı GM hafızasını profile.memory_profile ve güncel facts/status alanlarını döndürür. Bu değişiklik için supabase/migrations/20261224010000_npc_personality_context_v1.sql eklendi.
- S-02'nin normal, sıkıştırılmış ve ultra-sıkıştırılmış anlatı paketleri yapılandırılmış şahsiyet profilini korur. Anlatı yönetmeni kalıcı profili davranışa uygulamayı, gözlem/çıkarım/bilinmeyen ayrımını ve karakteri oyuncu memnuniyeti için yumuşatmama ilkesini açıkça tarif eder.
- Aynı prompt bütçelerinin üçünde de NPC DAVRANIŞ MOTORU V1 bulunur: NPC'nin bilgisi, güdüsü, oyuncu hamlesine yorumu, gözlenebilir tepki seçimi ve sınırı anlatıdan önce tutarlı biçimde değerlendirilir; iç değerlendirme oyuncuya açıklanmaz.
- Ayrı Gateway/Orchestrator kodunda profil, GM-özel kaynaktan doğrulanıp davranış planlayıcısına verilir; oyuncuya dönük narrator girdisine ham profil veya gizli gündem aktarılmaz.
- V4 PostgreSQL kabul testi artık V4 hafızasına profil yazıp S-02'nin GM-özel RPC'sinden aynı profili ve NPC facts kaydını geri okur.

## Henüz tamamlanmayanlar / dağıtım sınırı

- V4 veritabanı yazma RPC'sinde sunucu tarafı şahsiyet şeması doğrulaması yok. S-02 uygulama adımı modeli gelen profili uygulamadan önce doğrular; doğrudan GM anahtarıyla RPC çağıran başka bir istemci bu istemci denetimini atlayabilir. Canlıya geçmeden önce aynı sözleşme sunucu yazma sınırında da enforce edilmelidir.
- S-02 ekranı backend gm-orchestrator Edge Function'ını otomatik çağırmıyor. Mevcut oyun düzeninde profil, GM'nin kopyalayıp anlatıcıya gönderdiği S-02 bağlam paketine giriyor. Ayrı GM-özel davranış planlayıcısı/Orchestrator hâlâ taslak, yalnızca izole testlerle doğrulanmış bir backend parçası.
- İzole Supabase üzerinde gerçek S-02 → V4 write → legacy private context read hattının CI kabul testi çalıştırılmalı; gerçek Gemini sağlayıcı çağrısı henüz yapılmadı.
- Arşivlenmiş gerçek oyun durumlarıyla aynı girdide kör A/B karakter tutarlılığı ve anlatı kalitesi testi henüz yapılmadı.

Bu PR canlı Supabase'e migration uygulamaz, Edge Function dağıtmaz, secret değiştirmez, canlı oda/kampanya verisine dokunmaz. Migration yalnızca PR içindedir ve uygulanması ayrıca gerekir.
