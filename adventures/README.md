# GM Masası Macera Paketi — Sözleşme V1

Bu klasör, sürümlü macera paketlerinin içerik sınırıdır. İlk artırım statik paket doğrulaması ve gözcü önerisi doğrulamasını içerir.

## Paket sözleşmesi

- Protokol, şema sürümü, paket kimliği ve semver sürümü doğrulanır.
- Bölümler ve düğümler kararlı kimliklerle tanımlanır.
- Başlangıç düğümünün pakette bulunması zorunludur.
- NPC, ipucu ve sır referansları ayrı kimlik önekleri kullanır.
- Geçiş hedefleri aynı paket içindeki düğümlere bağlanır.
- Bilinmeyen alanlar, yinelenen kimlikler, hatalı referanslar, kopuk geçişler ve aşırı büyük paketler reddedilir.

## Olay ve kanıt sözleşmesi

Gözcü çıktısı yalnızca bir **öneri zarfıdır**. Şema; tur içi olay operation_id'sini, olay türünü, özne referansını, kanıt kaynağı türünü ve paket içinde tanımlanmış geçiş adaylarını doğrular.

Desteklenen kanıt referansları mevcut kaynaklarla sınırlıdır:

| Kaynak | Referans kimliği | Tek başına neyi gösterir? |
| --- | --- | --- |
| Oyuncu mesajı | `dnd_messages.id` (BIGINT metni) | Eylem/mesaj denendi veya yazıldı |
| GM_UPDATE_V4 makbuzu | `request_id` UUID | GM turunun kanonik kayda ulaştığı |
| Memory shadow olayı | `run_id + operation_id` | Hafıza farkı ve sunucunun kaydettiği kanıt sınıfı |
| S-02 yetenek kontrolü makbuzu | `receipt_id` UUID | Salt-okunur bekleyen kontrol sonucunun sunucu tarafından üretildiği |

Bu sürüm yalnızca GM'nin mevcut salt-okunur bekleyen yetenek kontrolü projeksiyonunu kanıt kaynağı olarak tanır. S-02 silah saldırısı makbuzu ve inisiyatif sonucu için Gözcüye uygun, oda kapsamlı okuma projeksiyonu henüz yoktur; bu sonuçlar V1'de olay kanıtı olarak kabul edilmez. Model `proof_status`, sonuç toplamı, isabet/hasar uygulaması, kaynak snapshot'ı, oda kimliği, tur numarası veya V4 request kimliği seçemez. Oda/tur/request bağlamı sunucunun güvenilir girdisinden gelir.

**Bir referansın yazım biçiminin geçerli olması, kaynağın gerçekten var olduğunu veya bu olayı kanıtladığını göstermez.** Resolver kaynakları aynı oda ve tur için sunucu tarafında okunmuş projeksiyonlardan alır; beklenen oda kimliği bu kaynak paketinin içinden değil, bağımsız ve güvenilir çağıran bağlamından verilir. Memory shadow olayı için `run status=applied` ve `proof_status=source_confirmed` gerekli ilk eşiklerdir; ancak tek başlarına yeterli değildir. Resolver ayrıca `event_kind`, `collection`, `change_type`, `claim` ve `evidence_snapshot` alanlarının önerilen olay türünü gerçekten destekleyip desteklemediğini denetlemelidir. Örneğin oyuncu mesajının kaydı eylemin denendiğini gösterebilir, fakat keşfin veya görevin başarıyla tamamlandığını tek başına kanıtlamaz. `gm_authored`, `historical_reference`, `unverified`, `missing`, `orphan` veya `stale` tek başına macera ilerlemesi kanıtı sayılmamalıdır. GM_UPDATE_V4 makbuzu yalnızca turun kaydedildiğini gösterir; anlatıdaki dünya iddiasının nesnel doğruluğunu değil. Oyuncu mesajı yalnızca girişimi gösterir; başarıyı değil.

## Kanıt Resolver V1

`supabase/functions/_shared/adventure-evidence-resolver.v1.ts` öneriyi ve paket sözleşmesini yeniden doğrular; ardından kaynak referanslarını aynı oda ve tur için sunulmuş kayıtlarla eşleştirir. Kaynak paketi en fazla 200 kayıt içerebilir ve bilinmeyen alan, yinelenen kaynak kimliği veya oda uyuşmazlığında bütün çözümleme durur. Oda kimliği, Resolver çağrısına kaynak paketinden bağımsız olarak verilmelidir.

Resolver kaynak seviyelerini birbirine karıştırmaz: oyuncu mesajı `attempt_only`, S-02 kontrol makbuzu `mechanical_result`, V4 makbuzu `durable_turn_commit`, doğrulanmış Memory Shadow kaydı ise `source_confirmed_provenance` üretir. Hiçbir seviye kendi başına dünya gerçeğini doğrulamaz. Resolver'ın ürettiği her olayda `truth_confirmed=false` ve `advancement_eligible=false` sabittir. Memory Shadow için run'ın `applied`, olayın `source_confirmed` olması yanında iddia, event kind, collection, change type, subject ve snapshot da eşleşmelidir. NPC kayıtları mevcut V4 adaptörünün kullandığı `npc_record` olay türüyle doğrulanır.

V1, S-02 silah saldırısı ve inisiyatif makbuzları için okuma projeksiyonu kullanmaz. `node_reached` olayı da mevcut hafıza adaptöründe düğüm kimlikli kanonik bir olay olarak üretilmediği için Resolver tarafından doğrulanmaz.

Geçiş adayları yalnızca sunucu tarafından verilen aktif düğümün paket içindeki geçişlerine bağlanabilir ve aynı önerideki olay operation_id'lerine referans vermelidir. Bütün kanıtlar çözümlense bile geçiş, türlenmiş bir tamamlanma politikası tanımlanana kadar `blocked` kalır. Bu doğrulama **geçişi kabul etmez ve aktif düğümü ilerletmez**.


## Türlenmiş Tamamlanma Politikası V1

Geçişte isteğe bağlı `completion_policy` tanımlanabilir. Bu alan, eski `completion_conditions` metinlerinin yerine geçmez; onlar açıklayıcı metin olarak kalır. Politika sürüm 1'de koşullar örtük olarak **ALL / hepsi** mantığıyla değerlendirilir:

```json
{
  "completion_policy": {
    "policy_version": 1,
    "requirements": [
      {
        "requirement_id": "requirement:kervan-izi",
        "event_type": "clue_discovered",
        "source_kind": "memory_shadow_event",
        "subject_ref": "clue:kervan-izi",
        "memory_change_type": "added"
      }
    ]
  }
}
```

Desteklenen koşul türleri:

- `clue_discovered`, `npc_fact_learned`, `quest_changed`, `decision_recorded`, `open_thread_changed`: Tam eşleşen türlenmiş özne ve desteklenen `Memory Shadow change_type` gerekir. Kaynak, Resolver'dan geçmiş `source_confirmed_provenance` olmalıdır.
- `roll_resolved`: S-02 makbuzundaki yetenek ve `success/failure` sonucu koşulla eşleşmelidir; kaynak `mechanical_result` olmalıdır.

Bir politikada 1–12 koşul bulunabilir. Koşulların her biri ayrı bir çözülmüş olay kaydıyla karşılanmalıdır; tek olay kaydı iki koşul için yeniden kullanılamaz. Oyuncu mesajı, anlatı kaydı, GM_UPDATE_V4 makbuzu ve desteklenmeyen olay türleri tamamlanma koşulu değildir.

Politika değerlendirmesi yalnızca kanıtların tanımlı koşullarla eşleşip eşleşmediğini raporlar. Bütün koşullar eşleştiğinde bile sonuç `status=blocked`, `reason=truth_authority_missing` olur. `truth_confirmed=false` ve `advancement_eligible=false` değişmez. Oda kapsamlı, yetkili macera/dünya durumu projeksiyonu eklenmeden geçiş kabulü veya düğüm ilerletme yapılmaz.

## Bilinçli olarak kapsam dışı

- Aktif oda/kampanya ilerleme durumu ve olay defteri yoktur.
- Kanıt gücü değerlendirmesi, geçiş kabulü veya dal ilerletme yoktur.
- Gemini / Macera Gözcüsü çağrısı yoktur.
- GM Orchestrator veya GM Context bağlantısı yoktur.
- Supabase tablo, RPC veya migration yoktur.
- Mevcut oyun mekanikleri, hafıza, NPC, görev, envanter, savaş veya sahne motorlarında değişiklik yoktur.
- Canlı veritabanına erişim veya deployment yoktur.

`entry_conditions` ve `completion_conditions` paket sözleşmesinde yalnızca açıklayıcı metin dizileridir; çalıştırılabilir koşul değildir.

## Testler

```sh
node --experimental-strip-types --test \
  supabase/functions/_shared/adventure-package.v1.test.mjs \
  supabase/functions/_shared/adventure-completion-policy.v1.test.mjs \
  supabase/functions/_shared/adventure-evidence.v1.test.mjs \
  supabase/functions/_shared/adventure-evidence-resolver.v1.test.mjs
```

Paket ve Gözcü doğrulayıcıları giriş nesnelerini değiştirmez. Resolver da saf ve salt-okunurdur; başarısız olayları ayrı listeler, bütün öneri çözümlenmediyse `ok=false` döndürür. Hiçbir dosya canlı akış tarafından çağrılmaz.
