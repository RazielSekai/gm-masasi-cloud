## GM Masası — Oda/Kampanya Ataması ve GM Bağlam Endpoint'i V1

### Amaç

Bir GM, kampanya manifestosunda kayıtlı ve bütün paketleri özel depoda doğrulanmış bir macerayı mevcut oyun odasına atayabilir. Atama, oda kaydından bağımsız bir idari işlem olarak çalışır; eski `dnd_create_room(p_room_name, p_player_name)` imzasını veya oyuncu davet akışını değiştirmez.

Endpoint ayrıca (a) kayıtlı kampanyalar için kompakt bir seçim listesi ve (b) atanmış odanın aktif sahne GM bağlamını döndürür. Bu liste tam manifestoyu içermez; GM bağlamı oyuncu istemcisine veya genel `gm-context` gateway'ine yönlendirilmemelidir.

### Yetkilendirme sınırı

Her istek şu iki doğrulamayı geçmek zorundadır:

1. Kalıcı Supabase kullanıcı JWT'si: Edge Function token'ı `/auth/v1/user` ile doğrular ve `is_anonymous=true` oturumlarını reddeder.
2. Oda GM yetkisi: mevcut `dnd_get_gm_player_roster_v1` RPC'si `room_code + gm_key` ikilisini doğrular ve güvenilir `room_id` değerini döndürür.

Yalnızca oyuncu `invite_key` değeri yeterli değildir. İstek gövdesindeki `room_id`, paket kimliği, nesne yolu veya digest hiçbir zaman yetkili oda/paket kimliği olarak kullanılmaz. Kampanya sürümü, yetkili manifestodan okunur. Storage ve kayıt RPC erişimi yalnızca Edge Function'ın service-role anahtarıyla yapılır.

### İstek sözleşmesi

Endpoint: `POST /functions/v1/gm-adventure-admin`

Üç işlem aynı protokolü kullanır. Her işlemde `room_code` ve `gm_key` üç işlemde de zorunludur.

#### Kayıtlı kampanyaları listeleme

```json
{
  "protocol": "GM_ADVENTURE_ADMIN_V1",
  "action": "list_campaigns",
  "room_code": "ABC123",
  "gm_key": "[GM oda anahtarı]"
}
```

Sonuç, en fazla 100 kayıtlı kampanya için yalnızca `campaign_id`, `campaign_version`, `title`, dünya paketi kimliği/sürümü, başlangıç macera kimliği ve kayıt zamanını içerir. Full manifest payload, private object path veya GM sırları bu RPC sonucunda yer almaz. Listeleme de kalıcı kullanıcı + oda GM doğrulamasından sonra yapılır. Henüz kayıtlı kampanya yoksa boş liste döner.
#### Kampanya atama

```json
{
  "protocol": "GM_ADVENTURE_ADMIN_V1",
  "action": "assign_campaign",
  "room_code": "ABC123",
  "gm_key": "[GM oda anahtarı]",
  "campaign_id": "razielin-intikami",
  "campaign_version": "1.0.0"
}
```

Sunucu sırası:
1. Permanent kullanıcı JWT'sini doğrular.
2. Oda kodu ve GM anahtarını mevcut roster RPC'siyle doğrular; oda UUID'sini sunucudan alır.
3. Kampanya manifestosunu immutable registry'den okur.
4. Dünya, macera ve dünya/kampanya referans paketlerini sabit private Storage yolundan yükler; gerçek ham bayt SHA-256'sını JSON parse işleminden önce kontrol eder.
5. Her paket türünün strict V1 şemasını ve bütün macera düğümlerinin referanslarını doğrular.
6. Her transitif bağımlılığın metadata registry'de aynı kimlik, tam sürüm ve digest ile kayıtlı olduğunu kontrol eder.
7. Manifestonun `start_adventure_id` modülünü ve onun `start_node_id` değerini seçer.
8. Service-role-only `gm_adventure_assign_campaign_v1` RPC'si tek transaction içinde immutable oda-kampanya atamasını ve revision `0` başlangıç cursor'ını oluşturur.
9. Oluşturulan veya mevcut cursor yeniden okunur; endpoint gerçek aktif düğüm/revision değerini döndürür.

Başarılı sonuç `status=assigned` veya aynı tam atama tekrarlandığında `status=already_assigned` olur. Aynı odaya farklı kampanya/sürüm/başlangıç ataması `409 conflict` ile reddedilir. Önceden bağımsız olarak oluşturulmuş bir macera cursor'ı varsa atama yapılmaz.

#### Aktif sahne GM bağlamını okuma

```json
{
  "protocol": "GM_ADVENTURE_ADMIN_V1",
  "action": "get_context",
  "room_code": "ABC123",
  "gm_key": "[GM oda anahtarı]"
}
```

Sunucu oda atamasını ve cursor'ı okur, manifestoyu ve bütün paketleri yeniden doğrular, cursor paket/sürüm kimliğinin atamayla eşleşmesini zorunlu tutar ve yalnızca `active_node_id` ile doğrudan ilgili referansları `buildAdventureGmContextV1` üzerinden oluşturur. Atanmamış oda `status=not_assigned` ve `context=null` döndürür.

GM bağlamı `GM_ADVENTURE_GM_CONTEXT_V1` protokolünü taşır. İçinde GM-only notlar, gizli kayıtlar, NPC başlangıç bilgileri ve gizli gündemler olabilir. Bu nedenle yalnızca yetkili Orchestrator içinde, modelin GM prompt'una verilebilir; oyuncu cevabı veya ortak context gateway yanıtı olarak geri döndürülmemelidir.

### Orchestrator bağlantısı

`gm-orchestrator` şu ortam değişkeni `true` olduğunda GM admin endpoint'inden `get_context` çağırır:

- `GM_ADVENTURE_CONTEXT_ENABLED=true`

Değişken ayarlı değilse veya `false` ise Orchestrator mevcut davranışını korur ve macera admin endpoint'ine ek istek yapmaz. Atanmış odada endpoint/Storage/registry hatası oluşursa feature açıkken tur fail-closed olur; eski bağlamla sessizce devam etmez.

Yeni macera bağlamı yalnızca iç model prompt'una eklenir. Oyuncu tarafı yanıtına, `gm-context` gateway'ine veya GM_MEMORY/GM_UPDATE yazma protokolüne doğrudan enjekte edilmez. Bu entegrasyon cursor'ı ilerletmez ve geçiş commit'i yapmaz.

### Gerekli migration sırası

Canlı ortamda, ayrı inceleme ve onaydan sonra şu migration'lar sırasıyla uygulanmalıdır:

1. `20261228170100_adventure_transition_commit_v1.sql`
2. `20261228170200_adventure_package_registry_v1.sql`
3. `20261228170300_adventure_room_campaign_assignment_v1.sql`
4. `20261228170400_adventure_campaign_directory_v1.sql`

Bu dört migration araştırma dalındaki PostgreSQL 17 disposable acceptance testlerinden geçmiştir; henüz canlı Supabase projesine uygulanmamıştır.

### Deploy önkoşulları

- `gm-adventure-private` isimli private Storage bucket oluşturulmalı, public erişim açılmamalı.
- World, adventure ve reference paketleri private publisher/import servisiyle yüklenip metadata registry'ye kaydedilmeli.
- Kampanya manifestosu yalnızca bütün bağımlılıkları doğrulandıktan sonra registry'ye eklenmeli.
- Dört migration canlıya sırasıyla uygulanmalı.
- `gm-adventure-admin` Edge Function deploy edilmeli; `SUPABASE_URL`, public/anon key ve service-role key sunucu ortamında bulunmalı.
- Admin endpoint'in gerçek Storage okuması ve oda ataması smoke-test edilmeli.
- Ancak bundan sonra `gm-orchestrator` için `GM_ADVENTURE_CONTEXT_ENABLED=true` açılmalı.

Bu repoda publisher, registry, loader ve admin endpoint kodu vardır. Üretim HTML arayüzünün GM paneline kayıtlı kampanyaları listeleyen ve seçilen kampanyayı mevcut odaya atayan bir seçici eklendi. Seçici yalnızca kalıcı Supabase hesabı ve oda GM anahtarı doğrulamasından sonra çalışır. Kullanıcıya açık özel paket import/publish ekranı ise henüz yoktur. Private bucket provision edilmediği ve canlı migration/deploy olmadığı için bugün canlı odalarda kullanıma hazır değildir.

### V1 sınırı ve önemli oyun kuralı

Bu entegrasyon yalnızca aktif sahne bağlamını hazırlar. Macera paketindeki 30 açıklayıcı geçişin hiçbiri henüz typed `completion_policy` içermiyor. Sunucu kanıt resolver'ı bu nedenle geçişleri kabul etmez. Hikâye metni, NPC'nin söylediği söz veya modelin 'görev tamamlandı' iddiası cursor ilerletme kanıtı değildir. Savaş çözümü, eşya teslimi/kaynak tüketimi, sahne/harita varışı, ödül ve XP gibi kanıt kaynakları ilgili otoriter motorlara bağlanmadan geçişleri etkinleştirmeyin.
