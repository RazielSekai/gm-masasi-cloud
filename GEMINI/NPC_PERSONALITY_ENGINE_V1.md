# NPC Şahsiyet Motoru V1

**Durum:** Kalıcı profil yazma/okuma ve GM-özel NPC rol yapma bağlamı Orchestrator entegrasyonuna bağlanıyor; üretim dağıtımı ve canlı oda testi ayrıca doğrulanmalıdır. 
**Temel sözleşme:** NPC_PERSONALITY_PROFILE_V1  
**Hedef entegrasyon:** GM_UPDATE_V4 → Külliyat/GM hafızası → GM Context Gateway → GM-özel NPC planlayıcısı → Gemini anlatıcı.

## Amaç

Yeni ve hikâye açısından anlamlı bir NPC ilk kez kaydedildiğinde kalıcı bir şahsiyet profili oluşturmak. Profil her tur yeniden üretilmez. Sahne sırasındaki ruh hâli, mevcut amaç, oyuncularla ilişkiler ve geçici baskılar kalıcı şahsiyetten ayrı tutulur.

Motorun hedefi modele daha uzun biyografi veya her tur daha fazla bağlam göndermek değildir. Kalıcı profil bir kez saklanır; davranış planlayıcısı yalnızca gereken kısa yapılandırılmış alanları kullanır.

## Sorumluluklar

1. **Karakter taslağı:** S-02 GM_UPDATE_V4 talimatı, ilk önemli karşılaşmada doğrulanmış NPC facts/quotes ve sahne davranışından kısa şahsiyet taslağını üretir. Bu işlem aynı V4 yanıtındaki NPC upsert'iyle yapılır; ayrı bir uzun biyografi veya her tur ek model çağrısı yoktur.
2. **Doğrulama:** npc-personality.ts, sürümü, NPC kimliğini, enum değerlerini, uzunlukları, alanları ve kanıt listesini denetler. Hatalı veya başka NPC'ye ait profil davranış planlayıcısına verilmez.
3. **Kalıcı kayıt:** personality_profile_v1, NPC'nin memory.npcs[] kaydında GM-özel alan olarak tutulur. Mevcut V4 upsert birleştirmesi bilinmeyen NPC alanlarını korur; facts artımlı birleştirmesi değişmeden kalır.
4. **Gizlilik:** Gateway'in oyuncuya dönük collections.npcs projeksiyonu personality_profile_v1 alanını doğrudan ve iç içe memory_profile yollarından çıkarır. GM-özel narrative_context.profile.memory_profile içinde kalır. S-02'nin mevcut manuel GM aktarımında bu veri, GM'nin kullandığı anlatıcı bağlamının parçasıdır; oyuncuya açık karakter koleksiyonuna yazılmaz.
5. **Davranış:** Kalıcı profil Gemini tarafından ilk karşılaşmada bir kez oluşturulur. Ayrı `private_agenda` alanı NPC'nin o kampanyada peşinde olduğu somut kişisel amacı, nedeni, yakın planı ve sakladığı niyeti tutar. Gemini bu gündemi ilk profille birlikte üretir; V4/NE yazımı ile aynı PostgreSQL transaction içinde, yalnızca boş alana bir kez kaydedilir. GM'nin elle yazdığı mevcut gündem otomatik üretimle ezilmez. `known_fact_refs` ve `unaware_fact_refs` ayrı olarak korunur. Anlatıcı bu GM-özel bağlamı NPC'yi simüle etmek için kullanır; oyuncuya ham veriyi dökmez.
6. **Anlatı:** S-02 manuel akışındaki profil paketi korunur. Orchestrator yolunda davranış planlayıcısı yardımcı cue üretir; ancak kalıcı kişilik, NPC'nin kendi bildiği facts, özel gündem ve ilişkiler narrator'a ayrıca GM-özel rol yapma bağlamı olarak verilir. NPC kendi geçmişini ve oyuncuların bilmediği kişisel olayları bilebilir; oyuncuların görmediği/duymadığı eylemleri otomatik olarak bilemez. Böylece cue, NPC'nin diyalog ve davranışlarını sınırlamaz; gizli bilgiler oyuncuya otomatik açıklanmaz.

## Profilin sınırları

- **Kalıcı şahsiyet:** mizaç, ahlaki yönelim, sosyal strateji, çatışma biçimi, aldatma eğilimi, empati kapsamı, ana motivasyon, korkular, zaaflar, sınırlar ve konuşma ritmi.
- **Geçici durum:** anlık duygu, stres, sahne hedefi, mevcut baskı ve o turdaki tepki current_state / sahne bağlamında kalır.
- **İlişki:** güven, romantizm ve kıskançlık mevcut ilişki modelinde kalır; şahsiyet profilinin içine gömülmez.
- **Gizli gündem ve bilgiler:** private_agenda, known_fact_refs, unaware_fact_refs ayrı özel bağlamda kalır.
- **Kanıt:** evidence.observed doğrudan sahne/fact/quote gözlemlerini, evidence.inferred kişilik tasarımındaki makul çıkarımları, evidence.unknown bilinmeyen kampanya kanonunu taşır. Kişilik motoru, NPC'nin kendi kişisel geçmişi ve özel gündemi için tutarlı yaratıcı başlangıç ayrıntıları üretebilir; bunlar GM-özel kalır ve oyuncuların bildiği facts sayılmaz.

## Oluşturma kuralı

Profil, adı ve kararlı npc_id kimliği bulunan sahne NPC'leri için ilk karşılaşma/kayıt sırasında otomatik oluşturulur; kullanıcı veya macera yazarı önceden kişilik, motivasyon, hedef, korku, zaaf, rol, fact ya da replik girmek zorunda değildir. İsimsiz kalabalık ve açıkça genel etiket taşıyan tek kullanımlık dekoratif kişiler profil üretimine girmez. Atlas/Külliyat bağlamında bulunup henüz GM hafızasında NPC kaydı olmayan aktif sahne karakteri, V4 yazımı sırasında yalnızca güvenli kimlik/görünüş/fact alanlarıyla GM hafızasına alınabilir ve aynı işlemde profili üretilebilir.

İlk profil status provisional olur. established ancak zaman içinde birden fazla tutarlı kanıt biriktiğinde kullanılabilir. Var olan profil tekrar oluşturulmaz; günlük ruh hâli değişikliği şahsiyet değişikliği sayılmaz. Profil değişikliği ayrı, kanıtlı revizyon gerektirir.

## Davranış ilkeleri

- İyi, kötü, çıkarcı, merhametli, korkak, cesur, zalim, manipülatif veya çelişkili karakterler mümkündür; sistem bütün NPC'leri oyuncuya dost veya ahlaken iyi varsaymaz.
- Kötülük veya düşmanlık yalnızca ırk, sınıf, görünüş, hami, lanet ya da anlatı sıfatından çıkarılmaz.
- Aynı profile sahip NPC'ler bile mevcut hedef, ilişki, bilgi, risk ve sahne koşulları nedeniyle farklı tepki verebilir.
- Profil davranışı tek başına zorunlu kılmaz. Bir NPC'nin yalan söyleme eğilimi, her repliğinin yalan olması demek değildir.
- Oyuncu karakterinin duygu, karar, rıza veya eylemi NPC profili tarafından belirlenmez.

## NPC bilgi sınırı — mevcut kanıt kapsamı

`known_fact_refs` / `unaware_fact_refs` sistemi oyuncu eylemlerini NPC belleğine otomatik kopyalamaz; yeni bir fact için NPC'nin adı, fact başlığı ve anlatıda öğrenme/duyma/görme/açıklama fiili aranır. **Ancak mevcut NE V2 kontrolü görüş/işitme geometrisi veya harita menzili doğrulaması değildir.** Bu nedenle uygulama katmanında doğrudan tanıklık/açık anlatım kuralı zorunlu tutulur; gerçek görüş hattı, ses erişimi ve mekânsal tanıklık için ayrı sunucu kanıtı gerektiği henüz tamamlanmamıştır. NPC'nin kişisel geçmişi ve private agenda'sı bu clue-tanıklık filtresinden ayrı GM-özel veridir.

## NPC tanıklık sınırı — mevcut NE V2 kanıt düzeyi

`known_fact_refs` ve `unaware_fact_refs` alanları NPC belleğini oyuncu bilgisinden ayrı tutar. Mevcut NE V2 veritabanı doğrulaması, bir bilginin öğrenilmesi için NPC'nin etkin sahne listesinde olmasını, NPC adını ve fact başlığını anlatıda bulmayı ve bir öğrenme/görme/duyma/açıklama fiilini arar. **Bu kontrol görüş hattı, sesin ulaşma mesafesi veya harita geometrisi hesaplamaz.** Bu nedenle anlatıcıya NPC'nin sahnede bulunmasının tek başına tanıklık olmadığı açıkça söylenir; gerçek görüş/işitme geometrisi ayrı bir sunucu kanıt motoru gerektirir ve burada tamamlanmış sayılmaz. NPC'nin kendi geçmişi ve GM-özel `private_agenda` bilgileri bu clue-tanıklık filtresinden ayrıdır.

## Veri sözleşmesi

supabase/functions/_shared/NPC_PERSONALITY_PROFILE_V1.schema.json normatif JSON Schema'dır. Şema serbest biyografi yerine kısa enum kümeleri ve sınırlı metin alanları kullanır. Toplam kayıt küçük kalacak şekilde her alanın öğe ve karakter sınırları vardır.

## Mevcut S-02 akışında tamamlananlar

- Ortak NPC_PERSONALITY_PROFILE_V1 şeması, TypeScript doğrulayıcısı ve sınırlandırılmış planlayıcı projeksiyonu.
- GM_UPDATE_V4 talimatı, adı ve kararlı kimliği olan önemli NPC'nin ilk kaydında profili bir defa üretir; anonim kalabalığı ve her tur yeniden üretimi dışarıda bırakır.
- S-02'nin GM_UPDATE_V4 önizleme/birleştirme adımı profilin alanlarını, NPC kimliğini, enumları ve toplam 1.400 karakterlik JSON bütçesini doğrular. İlk profili korur; sonraki revizyonu yalnızca revision tam bir artmışsa, en az iki yeni ve tutarlı gözlem eklenmişse ve kalıcı eğilimde kanıta dayalı değişiklik varsa kabul eder. Yerleşmiş profil provisional durumuna döndürülemez. Profilli NPC kaydı silinemez.
- S-02'nin kullandığı dnd_get_narrative_context_v1 GM-özel RPC'si, NPC'nin kayıtlı GM hafızasını profile.memory_profile ve güncel facts/status alanlarını döndürür. Bu değişiklik için supabase/migrations/20261224010000_npc_personality_context_v1.sql eklendi.
- S-02'nin normal, sıkıştırılmış ve ultra-sıkıştırılmış anlatı paketleri yapılandırılmış şahsiyet profilini korur. Anlatı yönetmeni kalıcı profili davranışa uygulamayı, gözlem/çıkarım/bilinmeyen ayrımını ve karakteri oyuncu memnuniyeti için yumuşatmama ilkesini açıkça tarif eder.
- Aynı prompt bütçelerinin üçünde de NPC DAVRANIŞ MOTORU V1 bulunur: NPC'nin bilgisi, güdüsü, oyuncu hamlesine yorumu, gözlenebilir tepki seçimi ve sınırı anlatıdan önce tutarlı biçimde değerlendirilir; iç değerlendirme oyuncuya açıklanmaz.
- Orchestrator'ın önceki tasarımında profil ve gizli gündem yalnızca dar davranış planlayıcısına veriliyor, ana anlatıcıya aktarılmıyordu. PR #68 bu kopukluğu giderir: doğrulanmış profil, özel gündem, NPC'nin kendi facts kayıtları, known/unaware fact referansları ve ilişkiler ayrı GM-özel rol yapma bağlamı olarak anlatıcıya iletilir. Anlatıcı bunları simülasyonda kullanır; oyuncuya ham veriyi otomatik açıklamaz.
- V4 PostgreSQL kabul testi artık V4 hafızasına profil yazıp S-02'nin GM-özel RPC'sinden aynı profili ve NPC facts kaydını geri okur.

## Henüz tamamlanmayanlar / dağıtım sınırı

- V4 veritabanı yazma sınırında NPC şahsiyet profili doğrulaması ve değişmezlik koruması artık `supabase/migrations/20261224011000_npc_personality_write_guard_v1.sql` ile bulunuyor. Trigger yeni/yenilenen profillerde şema, kimlik, enum, uzunluk ve toplam boyutu doğrular; profilli NPC kaydının silinmesini veya profilin kaldırılmasını engeller; revizyonu tam bir artırma, iki yeni gözlem ve kalıcı özellikte anlamlı değişim koşullarına bağlar.
- S-02 manuel anlatı akışı, mevcut NPC Personality V1 profilini kullanmaya devam eder. Orchestrator entegrasyonundaki özel bilgi aktarımı ve sahnedeki Atlas NPC'sini ilk kez GM hafızasına alma değişiklikleri PR #68 kapsamındadır; merge ve canlı Edge Function dağıtımı yapılmadan üretimde etkin sayılmaz.
- PostgreSQL 17 kabul testi, V4 hafızasına profil yazma ve legacy GM-özel RPC üzerinden geri okumayı; veritabanı seviyesinde izinsiz değişiklik/silme reddini ve kanıtlı revizyon kabulünü doğruluyor. S-02 izole SQL testinin PostgreSQL işi de geçti; izole Supabase Auth/tarayıcı işi son kontrolde servis başlangıcında çalışıyordu. Gerçek Gemini sağlayıcı çağrısı henüz yapılmadı.
- Arşivlenmiş gerçek oyun durumlarıyla aynı girdide kör A/B karakter tutarlılığı ve anlatı kalitesi testi henüz yapılmadı.

Bu PR canlı Supabase'e migration uygulamaz, Edge Function dağıtmaz, secret değiştirmez, canlı oda/kampanya verisine dokunmaz. İki migration yalnızca PR içindedir ve uygulanması ayrıca gerekir.
