# GM Masası Macera Paketi — Sözleşme V1

Bu klasör, sürümlü macera paketleri için bağımsız ve saf doğrulama sözleşmesidir. Paket, kanıt gözcüsü, kanıt resolver'ı, tamamlanma politikası ve kanonik oda durumu doğrulaması birbirinden ayrı katmanlardır. Hiçbiri kendi başına canlı oyun akışını değiştirmez.

## Paket sözleşmesi

- Protokol, şema sürümü, paket kimliği ve semver sürümü doğrulanır.
- Bölümler ve düğümler kararlı kimliklerle tanımlanır.
- Başlangıç düğümünün pakette bulunması zorunludur.
- NPC, ipucu ve sır referansları ayrı kimlik önekleri kullanır.
- Geçiş hedefleri aynı paket içindeki düğümlere bağlanır.
- Bilinmeyen alanlar, yinelenen kimlikler, hatalı referanslar, kopuk geçişler ve aşırı büyük paketler reddedilir.
- Geçişte isteğe bağlı `completion_policy` bulunabilir. Eski `completion_conditions` metinleri açıklayıcı kalır; çalıştırılabilir kural sayılmaz.

## Olay ve kanıt sözleşmesi

Gözcü çıktısı yalnızca bir **öneri zarfıdır**. Şema; tur içi olay operation_id'sini, olay türünü, özne referansını, kanıt kaynağı türünü ve paket içinde tanımlanmış geçiş adaylarını doğrular.

Desteklenen kanıt referansları mevcut kaynaklarla sınırlıdır:

| Kaynak | Referans kimliği | Tek başına neyi gösterir? |
| --- | --- | --- |
| Oyuncu mesajı | `dnd_messages.id` (BIGINT metni) | Eylem/mesaj denendi veya yazıldı |
| GM_UPDATE_V4 makbuzu | `request_id` UUID | GM turu/anlatı kaydının makbuz durumu |
| Memory Shadow olayı | `run_id + operation_id` | Uygulanmış hafıza farkı ve sunucunun kaydettiği kanıt sınıfı |
| S-02 yetenek kontrolü makbuzu | `receipt_id` UUID | Sunucu tarafından üretilen yetenek kontrolü sonucu |

Bu sürüm yalnızca mevcut salt-okunur S-02 yetenek kontrolü projeksiyonunu kanıt kaynağı olarak tanır. S-02 silah saldırısı ve inisiyatif sonuçları bu Gözcü sözleşmesinde kabul edilmez. Model `proof_status`, sonuç toplamı, kaynak snapshot'ı, oda kimliği, tur numarası veya V4 request kimliği seçemez. Oda ve tur bağlamı sunucunun güvenilir girdisinden gelir.

**Bir referansın yazım biçiminin geçerli olması, kaynağın gerçekten var olduğunu veya bu olayı kanıtladığını göstermez.** Resolver kaynakları aynı oda ve tur için sunucu tarafında okunmuş projeksiyonlardan alır; beklenen oda kimliği bu kaynak paketinin içinden değil, bağımsız ve güvenilir çağıran bağlamından verilir. Memory Shadow olayı için run'ın `applied` ve olayın `source_confirmed` olması ilk eşiklerdir; claim, event kind, collection, change type, subject ve evidence snapshot da eşleşmelidir. Oyuncu mesajı yalnızca girişimi gösterir. GM_UPDATE_V4 makbuzu tek başına anlatıdaki dünya iddiasını doğrulamaz.

## Kanıt Resolver V1

`supabase/functions/_shared/adventure-evidence-resolver.v1.ts` öneriyi ve paketi yeniden doğrular; sonra referansları aynı oda ve tur için sunulmuş kaynak kayıtlarıyla eşleştirir. Kaynak paketi en fazla 200 kayıt içerebilir. Bilinmeyen alan, yinelenen kaynak kimliği veya oda uyuşmazlığı bütün çözümlemeyi durdurur. Oda UUID'si Resolver'a bağımsız ve güvenilir çağıran bağlamından verilmelidir.

Kaynak seviyeleri:
- Oyuncu mesajı: `attempt_only`
- S-02 kontrol makbuzu: `mechanical_result`
- V4 makbuzu: `durable_turn_commit`
- Doğrulanmış Memory Shadow kaydı: `source_confirmed_provenance`

Bu kaynak seviyeleri birbirinin yerine geçmez. Her çözümlenmiş olayda `truth_confirmed=false` ve `advancement_eligible=false` sabittir. V1, S-02 silah saldırısı ve inisiyatif makbuzlarını kabul etmez. `node_reached` de mevcut hafıza adaptöründe düğüm kimlikli kanonik olay olarak üretilmediğinden doğrulanmaz.

## Türlenmiş Tamamlanma Politikası V1

Geçişin `completion_policy` alanı, serbest metin ifadeleri değil sınırlı ve bildirime dayalı kurallar içerir. Politika sürüm 1'de koşullar örtük olarak **ALL / hepsi** mantığıyla değerlendirilir ve 1–12 koşul taşıyabilir.

### Olay/kanıt tabanlı koşullar

- `clue_discovered`, `npc_fact_learned`, `quest_changed`, `decision_recorded`, `open_thread_changed`: Tam eşleşen özne ve desteklenen Memory Shadow `change_type` gerekir.
- `roll_resolved`: S-02 makbuzundaki yetenek ve `success/failure` sonucu eşleşmelidir.

Her olay tabanlı koşul ayrı bir çözülmüş olay kaydı kullanır. Oyuncu mesajı, GM anlatısı veya V4 makbuzu tek başına tamamlanma şartı değildir.

### Kanonik oda durumu tabanlı koşullar

`supabase/functions/_shared/adventure-state.v1.ts`, mevcut `dnd_get_gm_memory_v1` salt-okunur RPC'sinin döndürdüğü oda kapsamlı şekli doğrular. Kaynağın sözleşme alanları `room_id`, `turn_no`, `memory_revision` ve `gm_memory` şeklindedir. Bu okuma RPC'si ana daldaki mevcut migration'da tanımlıdır. Macera geçişi için eklenen özel cursor/makbuz tabloları ve servis rolüne özel RPC'ler yalnızca bu araştırma dalındaki migration dosyasında bulunur; canlı veritabanına uygulanmamıştır. `gm_adventure_get_transition_context_v1` aynı güvenilir oda kimliğini kullanarak snapshot ve oyuncu eylemi, S-02 kontrol makbuzu, uygulanmış Memory Shadow olayı ve V4+narrative receipt projeksiyonlarını tek çağrıda döndürür; istemci rolleri bu RPC'yi çağıramaz.

Kanonik durum kaynağının kuralları:
- `expectedRoomId` bağımsız, doğrulanmış sunucu bağlamından verilir; snapshot içindeki `room_id` ile eşleşmelidir.
- RPC `memory_revision` değeri, `gm_memory.revision` ile aynı olmalıdır.
- Snapshot `turn_no`, çözümlenen kanıt turunun tam olarak bir sonraki turu olmalıdır. Mevcut V4 kayıt yolu GM turunu aynı işlemde `turn_no + 1` yapar; eski veya daha ileri bir snapshot reddedilir.
- Durum tabanlı bir politika için aynı turdaki `durable_turn_commit` V4 makbuzu da zorunludur; makbuzun `memory_revision` değeri kanonik snapshot revizyonuyla eşleşmelidir.
- `quests`, `clues`, `decisions`, `open_threads` koleksiyonları mevcutsa dizi ve kararlı kimlikler içermelidir.
- Eksik koleksiyon `null/unknown` olarak kalır; boş diziyle karıştırılmaz.
- Yinelenen veya paket kimliğine dönüştürülemeyen kayıt kimlikleri reddedilir.

Durum tabanlı politika türleri:
- `quest_status_is`: `quest_ref` ve V4'te tanımlı görev durumlarından biri: `offered`, `accepted`, `in_progress`, `ready_to_turn_in`, `completed`, `failed`.
- `clue_present`: İpucunun kanonik `gm_memory.clues` koleksiyonunda var olması.
- `decision_present`: Kararın kanonik `gm_memory.decisions` koleksiyonunda var olması.
- `open_thread_present`: Açık konunun kanonik `gm_memory.open_threads` koleksiyonunda var olması.

İpucu, karar ve açık konu için bu sürüm yalnızca kayıt varlığını tanır; serbest metin içeriği veya enum olmayan durum alanlarından anlam çıkarmaya çalışmaz. `world_state` de serbest metin olduğu için hiçbir tamamlanma koşulunda değerlendirilmez. NPC fact tamamlanması da V1'in kanonik durum koşulu değildir; NPC kayıtlarında hangi alanın yetkili olacağı ayrıca tanımlanmalıdır.

Bu projeksiyondaki “kanonik” sözcüğü, sunucuda saklanan oda hafızasının kanonik okuma kaynağını belirtir; **bağımsız veya nesnel dünya gerçeği kanıtı anlamına gelmez**. `gm_memory` içindeki görev statüsü V4 GM katmanının kaydettiği durum beyanıdır ve `persisted_gm_memory_only` yetki etiketi taşır. Bu kayıt tek başına `source_confirmed` sayılmaz. İddianın dayanaklandırılması gereken geçişlerde uygun `source_confirmed_provenance` veya mekanik kanıt koşulu ayrıca istenmelidir. Oda hafızası, tarihsel olay iddiası ve oyuncu mesajı farklı kaynak sınıflarıdır. Durum koşullarının eşleşmesi dahi tek başına geçiş işlemini yetkilendirmez.

## Geçiş kararı ve güvenlik sınırı

Resolver hâlâ doğrudan geçiş kabul etmez: şartlar karşılansa bile değerlendirme `blocked / transition_commit_authority_missing` olarak kalır. Aktif düğüm yalnızca aşağıdaki ayrı CAS hazırlama katmanından bir plan üretilebilir.

## Transition Commit V1 — CAS hazırlama sözleşmesi

`supabase/functions/_shared/adventure-transition-commit.v1.ts` şu işlemleri yapar:

- İlk oda/paket imlecini paket başlangıç düğümünde revision 0 olarak hazırlar.
- Oda, paket kimliği/sürümü, aktif düğüm ve cursor revision değerlerini doğrular.
- Modelin geçiş hedefini paket tanımına karşı kontrol eder.
- Ham öneriyi ve oda kapsamlı kaynakları mevcut Resolver'dan yeniden geçirir.
- Bütün tamamlanma koşullarının sağlandığını ve aynı tur V4 makbuzunun snapshot hafıza revizyonuyla bağlandığını zorunlu tutar.
- Sunucunun ürettiği commit UUID'siyle idempotency uygular; aynı makbuz aynı niyetle tekrar gelirse `idempotent_replay`, farklı niyetle gelirse `idempotency_conflict` verir.
- Başarılı durumda yalnızca CAS planı üretir: beklenen aktif düğüm/revizyon ve hedef düğüm/yeni revizyon.

**TypeScript planlayıcısı saf koddur; tek başına veritabanına commit etmez.** `20261228170100_adventure_transition_commit_v1.sql` migration'ı özel cursor ve değiştirilemez makbuz tablolarını, servis rolüyle sınırlı RPC'leri tanımlar. Bu migration yalnızca disposable PostgreSQL 17 CI veritabanında test edilmiştir; canlı Supabase'e uygulanmamıştır. Sunucu adapter'ı artık Orchestrator tarafından aşağıdaki feature flag ve imzalı Runtime koşullarıyla çağrılabilir; canlı odalarda henüz etkin değildir. Ayrıntılar: `adventures/TRANSITION_COMMIT_V1.md`.

## Sunucu Geçiş Adaptörü

`supabase/functions/_shared/adventure-transition-adapter.v1.ts`, mevcut doğrulayıcıları ve SQL RPC'lerini dependency-injected bir sunucu akışında birleştirir. Oda UUID'sini ve runtime `operation_id` değerini yalnızca GM Orchestrator'ın önceden doğruladığı iç bağlamdan almalıdır. Commit UUID'si yalnızca doğrulanmış oda kimliği ve imzalı runtime `operation_id` değerinden sunucu tarafında kararlı UUIDv5 olarak türetilir; modelin seçtiği geçiş kimliği anahtara dahil edilmez. Böylece aynı imzalı işlem başka bir geçiş önerisiyle yeniden gönderilirse ilk kalıcı makbuzla çakışır ve ikinci bir geçiş yaratamaz.

Adaptör bir HTTP endpoint değildir ve tek başına kimlik doğrulamaz. `adventure-transition-supabase.v1.ts` servis rolüyle sabit PostgREST RPC bağımlılıklarını sağlar. Migration içindeki `gm_adventure.packages` deposu paketleri kimlik/sürümle saklar; doğrudan tablo erişimi kapalıdır, kayıtlı paket güncellenemez/silinemez ve aynı sürüme farklı içerik kaydı çakışma döndürür. `gm-adventure-admin.get_context`, Private Storage'dan ham bayt SHA-256 ve paket sözleşmesi doğrulanmış aktif macera paketini, GM bağlamını döndürmeden önce bu immutable geçiş deposuna idempotent biçimde kaydeder. Orchestrator da oda cursor'ından paketi tekrar yükleyen adapter'ı yalnızca imzalı Runtime işlemi ve başarılı V4 tur yazımı sonrasında çağırır.

## Dünya ve macera içerik katmanları

Bu motorun 256.000 bayt sınırı **tek bir V1 macera paketi** içindir; dünya veya kampanya toplamı için değildir. Dünya kanonu, kampanya manifesti, oynanabilir macera modülleri ve NPC/yer/ipucu/sır referans paketleri ayrı sürümlü içerik birimleri olmalıdır. Oda ilerlemesi ise değiştirilebilir oda durumunda tutulur.

Büyük tasarım kararı ve geçiş planı: `adventures/CONTENT_ARCHITECTURE_V1.md`.

Birinci Bölümün özgün Markdown kaynağı, macera runtime JSON'undan ayrı tutulur. Runtime paketinde yalnızca kaynak dosyası, kaynak sürümü ve SHA-256 özeti bulunur. GM sırlarını içeren gerçek kampanya paketi kullanıcı Library'sinde özel tutulur; açık GitHub kataloğuna konmaz.

Önemli: Mevcut 27 düğümlü Birinci Bölüm paketindeki 30 geçiş henüz türlenmiş `completion_policy` taşımıyor. Geçiş motoru bu politikaları zorunlu tuttuğu için bu geçişler şu anda commit edilemez. Metinsel `completion_conditions` otomatik kanıt değildir.

## Kaynak gizliliği

**Bu depo herkese açıktır.** GitHub kaynak yükleyicisinin okuduğu paket dosyaları da herkese açıktır. `gm_reference`, `secret_refs` veya GM notları bir gizlilik/erişim kontrolü değildir. Tam GM sırları içeren kampanyaları bu depoda yayımlama. Bu akış yalnızca açıkça kamuya açık olmasında sakınca olmayan veya sırlardan arındırılmış paketleri içindir. Özel kampanyalar güvenilir sunucu tarafında özel depoya kaydedilmelidir; özel kaynak seed/registration akışı tamamlanmadan oda ataması yapılmamalıdır. Ayrıntı: `adventures/packages/README.md`.

## Katalog ve kaynak yükleyicisi V1

`adventures/catalog.v1.json`, sürümlü kaynakların allow-list kataloğudur. Her girdi tam `package_id`, `package_version`, `status` (`draft`, `published`, `retired`) ve kimlik/sürümden türetilen sabit `path` taşır. Katalog boş olabilir; boş katalog hiçbir paketin atanabilir olmadığı anlamına gelir. `adventures/packages/README.md` dosya düzenini ve yayınlama kurallarını açıklar.

`supabase/functions/_shared/adventure-catalog.v1.ts`, katalog şemasını doğrular ve yalnızca tam kimlik+sürüm eşleşen `published` girdiyi çözümler. `adventure-catalog-source.v1.ts` GitHub `raw` kaynağını yalnızca 40 karakterlik commit SHA üzerinden okur; dal/etiket kullanmaz, katalog yolunu sabit tutar, dosya yolunu katalogdan gelen kanonik biçimde sınırlar, JSON boyutunu sınırlar ve paketi mevcut `adventure-package.v1.ts` doğrulayıcısından tekrar geçirir. Paket kimliği ve sürümünün hem katalog hem dosya içeriğinde eşleşmesi zorunludur.

Yükleyici yalnızca kaynak okur; paket kaydetmez, odaya atama yapmaz ve veritabanına yazmaz. Çağıran güvenilir sunucu akışı exact paket kimliği/sürümünü sağlamalıdır. Katalog şu anda bilerek boştur; gerçek macera içeriği henüz eklenmemiş veya yayımlanmamıştır.

## Bilinçli olarak kapsam dışı

- Branch'teki PostgreSQL migration'ının Supabase canlı veritabanına uygulanması.
- Gerçek macera içeriklerinin tamamlanması ve özel paketleri yüklemek için GM import/publish arayüzü.
- Canlı Supabase migration'ları ve `gm-adventure-private` Storage bucket'ının provision edilmesi.
- Macera ilerleme kanıtlarının savaş/hasar/HP, envanter/eşya teslimi, para, XP ve ödül motoru makbuzlarıyla genişletilmesi.
- Canlı deployment, canlı oda/oyuncu testi ve main'e merge.

Branch'te paket sözleşmesi, Private Storage yükleyici/yayınlayıcı/import servisi, oda-kampanya ataması, GM kampanya seçicisi, aktif sahne GM bağlamı ve feature-flag arkasında Orchestrator geçiş adapter bağlantısı bulunur. Katalog şu anda boştur; gerçek macera paketi henüz yayımlanmamıştır. Mevcut Birinci Bölümdeki 30 geçiş de türlenmiş `completion_policy` taşımadığından bunlar tamamlanma politikaları eklenmeden ilerleyemez. `entry_conditions` ve metinsel `completion_conditions` tek başına çalıştırılabilir kanıt değildir.

## Testler

```sh
node --experimental-strip-types --test supabase/functions/_shared/adventure-*.v1.test.mjs
```

TypeScript doğrulama/plan modülleri, evidence projection, paket adapter'ları ve admin/Orchestrator yolları Node regresyon testleriyle; SQL adapter'ı PostgreSQL 17 disposable CI fixture'ıyla denetlenir. Deno type-check, Orchestrator ve yeni evidence projection modülünü de kapsar. Bu CI testleri canlı Supabase migration'ı veya gerçek oda testinin yerine geçmez.


## Yeniden kullanılabilir referans paketleri V1

NPC, konum, bölge, grup, ipucu, sır, dünya bilgisi ve eşya kayıtları artık macera düğümlerinden bağımsız, sürümlü referans paketleri olarak tanımlanabilir. Referans paketi şeması, görünürlük kuralları ve GM/oyuncu projeksiyon sınırları için [REFERENCE_PACK_V1.md](./REFERENCE_PACK_V1.md) belgesine bakın.

Macera düğümleri `location_refs`, `region_refs`, `faction_refs`, `lore_refs` ve `item_refs` alanlarını da opsiyonel olarak destekler. Bu alanlar mevcut `npc_refs`, `clue_refs` ve `secret_refs` alanlarını genişletir; eski V1 macera paketleri geriye dönük uyumludur.

Bu doğrulama, referansın başka bir pakette gerçekten bulunduğunu veya doğru sürüme bağlandığını henüz kanıtlamaz. Kesin sürüm pinleme ve çapraz paket çözümlemesi kampanya manifestosu katmanında yapılacaktır.


## Kampanya manifestosu V1

Kampanya manifestosu bir dünya paketini, bir veya daha fazla macera modülünü ve referans paketlerini tam paket kimliği, SemVer sürümü ve SHA-256 digest ile sabitler. Başlangıç macerası manifestoda açıkça seçilir. Metadata bağımlılık çözümleyicisi eksik, yanlış türde veya digest'i uyuşmayan paketleri reddeder. Ayrıntılar için [CAMPAIGN_MANIFEST_V1.md](./CAMPAIGN_MANIFEST_V1.md) belgesine bakın.

Manifesto ve resolver saf doğrulama kodudur; henüz ham paket baytlarını yüklemez, digest hesaplamaz, özel paket kaydetmez veya odaya kampanya atamaz.


## Aktif sahne GM bağlamı V1

`buildAdventureGmContextV1`, manifesto ile sabitlenmiş macera modülünü ve gerekli referans paketlerini doğrular; yalnızca aktif düğümü ve o düğümün doğrudan referans verdiği kayıtları GM bağlamına ekler. İleri sahneler ve ilgisiz referanslar bağlama taşınmaz. Girdi digest'leri güvenilir sunucu yükleyicisi tarafından ham baytlardan hesaplanmış olmalıdır. Ayrıntılar için [GM_CONTEXT_BUILDER_V1.md](./GM_CONTEXT_BUILDER_V1.md) belgesine bakın.

Bu yardımcı `gm-adventure-admin.get_context` ve `GM_ADVENTURE_CONTEXT_ENABLED=true` arkasındaki Orchestrator yolunda kullanılır; yalnızca GM prompt'una eklenir ve oyuncu görünümü olarak kullanılamaz.


## Dünya paketi V1

Dünya paketi, dünya özetini ve dünya genelinde kullanılan referans paketlerinin tam sürüm/digest sabitlemelerini taşır. Birden fazla kampanya aynı dünya paketini kullanabilir; kampanya manifestosu bunun üzerine macera modüllerini ve yerel referansları ekler. Ayrıntılar için [WORLD_PACKAGE_V1.md](./WORLD_PACKAGE_V1.md) belgesine bakın.


## Güvenilir kampanya paket yükleyicisi V1

`loadAdventureCampaignPackagesV1`, dünya/macera/referans paketlerini güvenilir sunucu byte-source adapter'ından alır; parse işleminden önce ham bayt SHA-256'sını doğrular, her paketin strict şemasını kontrol eder ve bütün macera düğümlerinin referanslarını çözer. Ayrıntılar için [PACKAGE_LOADER_V1.md](./PACKAGE_LOADER_V1.md) belgesine bakın.

Yükleyici saf ve dependency-injected bir modüldür. Private Storage byte-source, publisher, import servisi, metadata registry ve oda-kampanya atama Edge Function'ı kodlanmıştır. Ayrıca GM Orchestrator aktif sahne bağlamını çağırır. Ancak private bucket henüz provision edilmediği için bu zincir canlı projede çalışır durumda değildir.


## Supabase Private Storage byte source V1

`createAdventurePackageStorageByteSourceV1`, paket yükleyicisini sabit `gm-adventure-private` bucket'ına ve doğrulanmış paket kimliğinden türetilen nesne yoluna bağlar. Ham baytları streaming boyut sınırı ve timeout ile okur; URL/path istemci girdisi kabul etmez. Okuma adapter'ı salt-okunurdur; ayrı publisher kodu upload yapabilir. Canlı Storage bucket henüz provision edilmemiştir. Ayrıntılar için [PRIVATE_STORAGE_ADAPTER_V1.md](./PRIVATE_STORAGE_ADAPTER_V1.md) belgesine bakın.

Paket yayınlama tarafında `createAdventurePackagePublisherV1`, world/adventure/reference JSON baytlarını şema doğrulaması ve SHA-256 sonrasında `x-upsert=false` ile aynı private bucket'a kaydeder. Aynı paket sürümünün üzerine yazmaya izin vermez. Publisher manifestoyu kaydetmez veya odaya kampanya atamaz.


## Paket ve kampanya kayıt RPC adapter'ı V1

`createAdventurePackageRegistrySupabaseV1`, publisher'ın döndürdüğü metadata'yı sabit service-role RPC'siyle kayıt eder; paket metadata'sını okur; kampanya manifestosunu kayıt öncesi ve okuma sonrasında strict doğrular. Doğrudan tablo erişimi yapmaz ve yalnızca sabit RPC adlarını çağırır. Araştırma dalındaki `20261228170200_adventure_package_registry_v1.sql` migration'ının disposable PostgreSQL 17 testi başarılıdır; migration canlı projeye uygulanmamıştır.

`createAdventurePackageImportServiceV1`, paket yayınlama ve metadata kaydını sıralı bir akışta birleştirir. Kampanya manifestosu kayıt edilmeden önce özel Storage'daki gerçek ham paket baytlarını yeniden okur; SHA-256, her paket şeması ve tüm çapraz referanslar doğrulanmadan registry'ye yazmaz. Registry adımı başarısız olursa yüklenmiş fakat indekse kaydedilmemiş immutable nesneyi açıkça rapor eder; otomatik silme veya üzerine yazma yapmaz.

Kampanya kaydı öncesinde import servisi ayrıca dünya paketinin içinden gelenler dahil bütün transitif paketlerin metadata registry'de tam sürüm ve aynı SHA-256 ile kayıtlı olduğunu kontrol eder. Herhangi biri eksik veya digest'i farklıysa manifestonun registry kaydı yapılmaz.


## Oda-kampanya ataması V1

`gm-adventure-admin` Edge Function, mevcut GM yetkisini koruyarak (kalıcı Supabase kullanıcı JWT'si + `room_code` + `gm_key`) bir kampanyayı mevcut odaya atar. Önce manifestoyu ve private Storage'daki bütün transitif paketleri gerçek ham bayt SHA-256, strict şema, metadata ve çapraz referans kontrollerinden geçirir. Ardından `gm_adventure_assign_campaign_v1` aynı veritabanı transaction'ında değiştirilemez oda-kampanya bağını ve ilk macera cursor'ını oluşturur. `get_context` sırasında aktif macera paketi de SHA-256 doğrulaması sonrası geçiş motorunun immutable SQL paket deposuna idempotent olarak kaydedilir; kayıt hatası olursa GM bağlamı fail-closed döner. Aynı atama tekrarlandığında `already_assigned`, başka kampanya/başlangıç ile tekrarlandığında conflict döner. Ayrıntılar için [ROOM_CAMPAIGN_ASSIGNMENT_V1.md](./ROOM_CAMPAIGN_ASSIGNMENT_V1.md) belgesine bakın.

## GM Orchestrator aktif macera bağlamı

Orchestrator, `GM_ADVENTURE_CONTEXT_ENABLED=true` olduğunda admin endpoint'inden doğrulanmış aktif sahneyi alır ve yalnızca GM prompt'una ekler. Macera cursor'ı için ikinci ve varsayılan kapalı bayrak `GM_ADVENTURE_TRANSITION_COMMIT_ENABLED=true` gerekir. Geçiş araçları ayrıca yalnızca imzalı `GM_NARRATIVE_BRIDGE_V1` Runtime bağlamında ve aynı turdaki `submit_gm_update_v4` kalıcı yazımı başarılı olduktan sonra açılır. Önce `get_adventure_evidence_context` aynı oda/tur kanıt kimliklerini sınırlı bir GM görünümünde sunar; sonra `propose_adventure_progress` tek aday önerisini imzalı Runtime operation ID'si ve sunucunun doğruladığı oda UUID'siyle adapter'a verir. Adapter kanıtları ve V4 makbuzunu veritabanından yeniden okur, completion policy'yi doğrular ve CAS commit uygular. Kanonik snapshot, ham oyuncu mesajı ve evidence snapshot modele aktarılmaz. Flag varsayılan kapalıdır; migration ve private Storage bucket canlıya alınmadan açılmamalıdır. Mevcut Birinci Bölümdeki 30 geçiş typed completion policy eksikliği nedeniyle hâlâ ilerleyemez.

Kayıtlı kampanyalar için `action: "list_campaigns"` eklendi. Liste yalnızca küçük seçim metadata'sı döndürür (campaign ID/version, title, world ve start adventure); tam manifestoyu veya GM sırlarını içermez. RPC service-role-only'dir ve Edge Function bunu oda GM yetkisini doğruladıktan sonra çağırır.

Kampanya dizini migration'ı `20261228170400_adventure_campaign_directory_v1.sql` ile eklenmiştir. `gm_adventure_list_campaigns_v1()` yalnızca service-role tarafından çalıştırılır ve kayıtlı kampanyaların kompakt seçim metadata'sını döndürür; full manifestoları veya paketleri döndürmez.



### Geçiş adapter'ının Orchestrator bağlantısı V1

Geçiş akışı `GM_ADVENTURE_CONTEXT_ENABLED=true` ve `GM_ADVENTURE_TRANSITION_COMMIT_ENABLED=true` bayraklarının ikisini de ister; ikinci bayrak varsayılan kapalıdır. Araçlar yalnızca imzalı Runtime bridge ve başarılı aynı-tur V4 yazımı sonrasında kullanılabilir. Evidence projection yalnızca aynı oda/tur mesaj kimliklerini, S-02 makbuzlarını, source-confirmed Memory Shadow iddialarını ve V4 receipt kimliklerini gösterir; ham mesajı, kanonik oda snapshot'ını veya kaynak snapshot'larını göstermez. Adapter bu kaynakları commit öncesi veritabanından yeniden çözer.

Bir Runtime işlemi en fazla bir geçiş adayı commit edebilir. Commit sonucu `committed` veya `idempotent_replay` değilse sahne ilerlemiş sayılmaz. Şu an action attempt, S-02 ability check, source-confirmed Memory Shadow ve V4 receipt kanıtları desteklenir. Savaş, hasar/HP, eşya/envanter, para, XP ve ödül sonuçları engine receipt'leri bağlanana kadar kapsam dışıdır. Gerçek paket katalog girdileri ve completion policy'ler tamamlanmadan canlı oda akışı kullanıma hazır değildir.

## Üretim arayüzünde GM kampanya seçicisi

`s02/GM_Masasi_A16_35_1_S02_V5_LIVE_STANDALONE.html` içindeki GM paneline kayıtlı kampanyaları yükleyen ve seçilen sürümü mevcut odaya atayan bir kart eklendi. Bu kart kalıcı Supabase kullanıcı oturumu ve oda `gm_key` yetkisi olmadan çalışmaz; oyuncu davet anahtarını kullanmaz. Paket import/publish ekranı henüz yoktur. Arayüzdeki inline JavaScript blokları için `scripts/check-standalone-inline-js.mjs` CI sözdizimi denetimi eklendi.

Kampanya seçicinin GM panelindeki davranışı, kalıcı hesap şartı, oda GM key sınırı ve canlıya geçiş önkoşulları için [GM_CAMPAIGN_SELECTOR_UI_V1.md](./GM_CAMPAIGN_SELECTOR_UI_V1.md) belgesine bakın.
