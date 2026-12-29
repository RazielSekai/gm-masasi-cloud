# Macera Geçiş Kanıtları — Yetkinlik Matrisi V1

## Amaç ve güvenlik sınırı

Bu belge, macera paketi geçişlerinin hangi kalıcı sunucu kayıtlarıyla kanıtlanabileceğini ve nerelerde gerçek bir makbuz/evaluator bulunmadığını ayırır.

**Kural:** anlatıcı metni, oyuncu mesajı, istemci tarafından gönderilen `completed=true` benzeri bir alan veya sahne JSON'unda görülen koordinat tek başına geçiş kanıtı değildir. Bir gereksinim ancak oda/kampanya/karakter kapsamı doğrulanmış sunucu kaynağından okunabiliyor ve transition evaluator tarafından doğrulanabiliyorsa yürütülebilir.

Bu dokümandaki `adventure2014/engine/transition-policy.v1.mjs` modülü politika yapısını ve kanıt yetkinliğine göre hazırlık durumunu doğrular; tek başına geçiş yürütmez, XP/para/eşya vermez, savaş bitirmez veya konum değiştirmez. Ayrı runtime yürütücüsü entegrasyon dalında `adventure-evidence-resolver.v1.ts` ve `adventure-transition-adapter.v1.ts` üzerinden kanıtları oda/tur kapsamında çözer; `gm_adventure_commit_transition_v1` ile değiştirilemez makbuz ve revision/CAS kontrolü yapar.

## Ana dalda bulunan kanıt kaynakları

| Kanıt türü | Veri kaynağı / yazıcı | Kaynak durumu | Geçiş için neden henüz yeterli değil? |
|---|---|---:|---|
| Oyuncu envanter işlemi | `dnd_inventory_op_receipts`, `dnd_inventory_events`; GM_UPDATE_V3/V4 | Kısmi | Resolver aynı V4 request/tur, işlem yönü, item_id ve miktarı doğrular; henüz belirli alıcı oyuncuya bağlamaz ve NPC'ye teslimi kanıtlamaz. |
| Para defteri hareketi | `dnd_currency_ledger`; GM_UPDATE_V4 `currency_ops` | Kısmi | Resolver aynı V4 request/tur içindeki `quest_reward` kredisini ve kupürleri doğrular; henüz belirli alıcı oyuncuya bağlamaz. |
| Savaş etkisi | `gm_combat.domain_events`, `owner_command_receipts`, `combatant_states`; Combat Owner | Var | Hasar/HP/durum olayları var; tek başına düşman yenilgisi, savaş terminali veya görev başarısı demek değildir. |
| Koşul durumu | `combatant_states.conditions`; Combat Owner etkileri | Kısmi | Koşullar saklanır/okunur; kampanya geçişine bağlı hedef/süre değerlendiricisi yok. |
| Büyü atımı | V5 Runtime / Combat Owner makbuzları | Var | Büyü atımı ritüelin veya hikâye sonucunun tamamlandığını kanıtlamaz. |
| Sahne belgesi | `gm_scene.room_scenes`, `scene_revision_events` | Kısmi | Sahne kaydı ve koordinatlar vardır; oyuncu hareketi/varış olayı yoktur. |
| GM_UPDATE_V4 makbuzu | `dnd_gm_update_v4_receipts` | Kısmi | Genel GM güncellemesi makbuzu transition'a özgü, imzalı bir onay değildir. |
| Karakter XP'si | `dnd_players.character.xp`, `levelUpState` | Kısmi | Mevcut XP ve level-up kuyruğu tutulur; görev kaynağına bağlı değişmez XP ödül defteri yoktur. |

## Entegrasyon dalında eklenen kanıt okuyucuları

| Kanıt türü | Durum | Sınır |
|---|---|---|
| Oyuncu eylemi | Uygulandı | Aynı oda/tur `action` veya `chat` mesajını ve oyuncu rolünü doğrular; yalnızca girişim kanıtıdır. |
| S-02 yetenek kontrolü | Uygulandı | Tüketilmiş, aynı oda/tur `check` makbuzunda yetenek, DC, toplam ve başarı tutarlılığını doğrular; saving throw geneli değildir. |
| Memory Shadow olayı | Uygulandı | Yalnızca `applied` ve `source_confirmed`; kaynak snapshot, semantic type ve id eşleşmesi yeniden doğrulanır. |
| V4 anlatı makbuzu | Uygulandı | Aynı turda anlatının kaydedildiğini kanıtlar; tek başına hikâye olgusunu kanıtlamaz. |

Bunlar kanıt okuyucusu ve CAS commit altyapısı bulunduğu anlamına gelir; her kanıt türü her geçiş için yeterli değildir. Oyuncu envanter ve para kaynakları şu an alıcı karakter/oyuncu seçicisi bakımından kısmi olduğundan readiness motoru bunları `ready` saymaz.

## Eksik kanıt kaynakları

| Kanıt türü | Eksik parça |
|---|---|
| Dal seçimi makbuzu | Seçilen `transition_id` için kalıcı oda/karakter bağlı seçim makbuzu. |
| Sahneye varış makbuzu | Yetkili hareket/varış olayı ve idempotent receipt. |
| NPC'ye eşya teslimi | NPC envanter/sahiplik modeli ve oyuncu→NPC atomik transfer receipt'i. |
| Karşılaşma bitişi | Combat Owner tarafından üretilmiş, yenilgi/terminal durumunu bildiren receipt. |
| Tüketilen bileşen | Büyü sahibi içinde atomik bileşen envanter tüketimi. Mevcut spell owner tüketilen malzeme için `SPELL_CONSUMED_MATERIAL_OWNER_REQUIRED` ile bloke olur. |
| Üretim | Girdi malzemeleri, tarif, çıktı miktarı ve zanaatkâr onayını aynı işlemde bağlayan crafting receipt'i. |
| XP ödülü | Oyuncu, miktar, görev/transition source_ref ve operation id içeren değişmez XP award ledger'ı. |
| NPC anlaşması / GM geçiş onayı | Transition id, actor, oda, kampanya ve revision'a bağlı ayrı onay/olgu makbuzu. |

Makinece okunabilir kaynak: `adventure2014/contracts/evidence-capabilities.v1.json`.

## Transition Policy V1 davranışı

Her geçiş şu alanları taşımalıdır:

- `policy_id`, `transition_id`, kaynak ve hedef node.
- `policy_kind`: `node_completion` veya `branch_selection`.
- `evaluation_mode`: `all` veya `any`.
- Her gereksinim için `evidence_type`, açık seçici (`selector`) ve kaynak yetkinliği.
- `evaluation_status`: `blocked` veya `ready`; `blockers` listesi.

`ready` ilanı yalnızca capability matrix kaynağın kalıcı olduğunu **ve** server-side transition evaluator'ın uygulandığını bildiriyorsa kabul edilir. Kaynak tablosunun var olması tek başına yeterli değildir. İstemci kanıt payload'ı bu API'nin girdisi değildir.

## Doğrulama komutu

```bash
node --test adventure2014/tests/transition-policy.v1.test.mjs
```

Politika doğrulayıcısı şu an readiness denetimidir; bir kampanya runtime'ı değildir. Bütün geçiş kanıt okuyucuları, yetki kapsamı, freshness/revision kontrolü ve idempotent karar receipt'i uygulanmadan hiçbir geçiş yürütülebilir kabul edilmemelidir.
