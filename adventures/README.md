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

**Bir referansın yazım biçiminin geçerli olması, kaynağın gerçekten var olduğunu veya bu olayı kanıtladığını göstermez.** Sonraki resolver adımında kaynak aynı oda ve tur içinde yeniden okunmalıdır. Memory shadow olayı için `run status=applied` ve `proof_status=source_confirmed` gerekli ilk eşiklerdir; ancak tek başlarına yeterli değildir. Resolver ayrıca `event_kind`, `collection`, `change_type`, `claim` ve `evidence_snapshot` alanlarının önerilen olay türünü gerçekten destekleyip desteklemediğini denetlemelidir. Örneğin oyuncu mesajının kaydı eylemin denendiğini gösterebilir, fakat keşfin veya görevin başarıyla tamamlandığını tek başına kanıtlamaz. `gm_authored`, `historical_reference`, `unverified`, `missing`, `orphan` veya `stale` tek başına macera ilerlemesi kanıtı sayılmamalıdır. GM_UPDATE_V4 makbuzu yalnızca turun kaydedildiğini gösterir; anlatıdaki dünya iddiasının nesnel doğruluğunu değil. Oyuncu mesajı yalnızca girişimi gösterir; başarıyı değil.

Geçiş adayları, yalnızca sunucu tarafından verilen aktif düğümün paket içindeki geçişlerine bağlanabilir ve aynı önerideki olay operation_id'lerine referans vermelidir. Bu doğrulama **geçişi kabul etmez ve aktif düğümü ilerletmez**.

## Bilinçli olarak kapsam dışı

- Aktif oda/kampanya ilerleme durumu ve olay defteri yoktur.
- Kanıt referanslarının gerçek kaynaklara karşı çözülmesi yoktur.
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
  supabase/functions/_shared/adventure-evidence.v1.test.mjs
```

İki doğrulayıcı da giriş nesnesini değiştirmez. Başarılı sonuç orijinal nesneyi; başarısız sonuç sabit issue kodları ve JSON yollarını döndürür.
