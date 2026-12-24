# NPC Şahsiyet Motoru V1

**Durum:** İlk entegrasyon dilimi; taslak, canlıya dağıtılmadı.  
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

## İlk dilimde tamamlananlar

- Ortak şema ve saf TypeScript doğrulayıcı/projeksiyon modülü.
- S-02 GM_UPDATE_V4 prompt'una tek seferlik profil oluşturma ve mevcut NPC kaydına yazma sözleşmesi eklendi.
- Adı/kimliği olmayan veya profil sahibi olan NPC'leri atlayan aday seçimi.
- Kanıtla sınırlı, özel gündem/ilişki alanı taşımayan profil taslak girdisi.
- Oyuncuya dönük NPC memory projeksiyonundan şahsiyet profilini çıkarma.
- Orchestrator planlayıcısına doğrulanmış kısa profil aktarımı ve genişletilmiş gözlemlenebilir davranış seçenekleri.
- Gateway, Orchestrator ve S-02 sözleşme testleri.

## Henüz yapılmayanlar / dağıtım sınırı

- GM_UPDATE_V4 sunucu yazma yolunda bu iç içe alan için ayrı şema doğrulaması ve idempotent profil revizyon makbuzu eklemek.
- S-02'nin V4 hafıza yazımı ile taslak Orchestrator hâlâ tek bir uçtan uca tarayıcı akışında birleştirilmedi. S-02 profili V4 memory upsert ile yazar; Orchestrator'ın özel Gateway okuması profili kullanabilir, ancak bu iki hattın uygulama düzeyindeki çağrı bağlantısı ayrıca tamamlanmalıdır.
- Tam S-02 ekran/Orchestrator bağlantısı.
- İzole Supabase test projesinde ilk karakter yaratımının gerçek Gemini ile denenmesi.
- Arşivlenmiş gerçek oyun durumlarıyla kör A/B karakter tutarlılığı testi.

Bu PR yalnızca kod ve test dosyalarını değiştirir. Supabase migration, deploy, secret, canlı oda veya canlı kampanya verisine dokunmaz.
