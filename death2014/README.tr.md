# D&D 5e 2014 ölüm kurtulmaları

Bu motor S-02 kimlik, onaylı zar ve oyuncu görünürlüğü katmanlarının üzerine kurulur. Kanonik V5 migration kopyası `supabase/migrations/20261226180000_death_saves_2014.sql` yolundadır; önce S-02 kimlik/izin/görünürlük zinciri kurulmalıdır. Bu geliştirme commit'i canlı Supabase'e migration uygulamaz.

## Mimari

- `dnd_players.character` HP, geçici HP ve durum listesinin kaynağıdır. Özel tablolar yalnız ölüm sayaçlarını, durumu, iyileşme zamanını ve olay geçmişini tutar.
- `gm_death2014.reduce` saf geçiş işlevidir. Zar sonucu ve oyun saati dışarıdan verilir. Üretimde bu değerleri sunucu sağlar.
- Mevcut `gm_memory.combat` tur otoritesidir. Oda kaydındaki tur değişince tetikleyici, o anda baygın olan yönetilen oyuncu için tek ölüm kurtulması üretir. Tur ortasında 0 HP'ye düşmek aynı turda zar üretmez. Savaş dışındaki zaman, `game_time_seconds` ile ilerler.
- 1d4 saatlik süre dengelenme anında sunucuda belirlenir. Oyun saati süreye ulaşınca 1 HP geri verilir. Zarlar PostgreSQL UUID v4 rastgele baytlarından reddetme örneklemesiyle üretilir.
- Oda kilidi, olay kimliği, durum revizyonu ve tur başına benzersiz indeks tekrarları ve eşzamanlı yazmaları sınırlar. Oyuncu yalnız kendi sonucunu okuyabilir. GM işlemleri mevcut oda anahtarıyla doğrulanır.
- Hasar miktarı direnç ve benzeri etkiler çözüldükten sonra, kritik bilgisiyle birlikte GM tarafından gönderilir. Geçici HP önce düşülür. 0 HP'deki hasar ve anlık ölüm ayrıca değerlendirilir.
- Medicine, S-02'nin onaylı `wis/medicine` makbuzunu hedefe bağlı içerik özetiyle tüketir. DC 10 sunucuda değerlendirilir. Spare the Dying gibi güvenilir dengeleme etkileri GM'nin `stabilize` olayıyla uygulanır.

## Bağlantı

Ölüm paneli `html-integration.js` kaynağından hem `s02/GM_Masasi_A16_35_1_S02.html` hem de `docs/s02/GM_Masasi_A16_35_1_V5_Test.html` ana uygulama IIFE kapsamına gömülüdür. Panel GM'ye etkinleştirme, çözümlenmiş hasar/iyileştirme, dengeleme ve Tıp izni işlemlerini sunar. Oyuncu kendi durumunu ve ölüm kurtarması sonucunu görebilir. CI, panelin gerçek HTML içinde tam bir kez bulunduğunu ve gömülü script'in sözdizimini doğrular. `bridge.cjs` bağımsız RPC adaptörüdür. Örnek çağrı düzeni aşağıdadır.

```js
const death = createDeathBridge((name, args) => supabase.rpc(name, args), roomCode);
const current = await death.gmStatus(gmKey, memberId);
const result = await death.gmEvent(gmKey, memberId, eventId, current.revision,
  'damage', { amount: resolvedDamage, critical: isCritical });
// eventId bir UUID olmalı ve aynı olay yeniden gönderilirse korunmalı.
// Oyuncu görünümünde mevcut combat kaydıyla son tur sonucu okunabilir.
const turnResult = await death.onTurn(combat, memberId);
```

GM önce `enroll` ile oyuncuyu etkinleştirir. Yönetilen oyuncuların HP ve geçici HP değişiklikleri doğrudan eski kayıt yollarından yapılamaz. Hasar ve iyileştirme için `gmEvent` kullanılmalıdır. S-02 Medicine akışında GM `authorizeMedicine` ile izin verir, şifacı `rollMedicine` ile zar atar ve dönen `receipt_id` GM'nin `medicine` olayına aktarılır. Hedef, izin, tur ve karakter onayı sunucuda doğrulanır.

## Kapsam ve dağıtım

Ölüm paneli arayüze bağlandı; ancak eski hasar, iyileştirme ve GM önizleme yolları henüz ölüm olaylarına yönlendirilmedi. Yeni panel üzerinden çözümlenmiş miktarlar girilir. V5 Combat Owner henüz authoritative tur ilerletme/saldırı/hasar eylem sahibi olmadığından panelin otomatik ölüm zarı tetikleyicisi V5 encounter turuna bağlı kabul edilmez. Yönetilen oyuncularda eski HP yazıları güvenlik amacıyla reddedilir. Panelde ağ hatası alan istek aynı olay kimliğiyle yeniden gönderilebilir. Sayfa yenilenirse bekleyen istek belleği kaybolur ve durum kontrol edilmelidir. Bu yollar bağlanmadan toplu etkinleştirme yapılmamalıdır. V5 dalındaki PostgreSQL 17 CI, bu migration'ı aynı V4 + S-02 fixture üzerinde ayrıca uygular ve ölüm geçişi, koruma, makbuz ve concurrency testlerini çalıştırır; bu test production deployment değildir. GM güncellemesinde karakterin eski kopyasının tekrar yazılmaması gerekir.

S-02 karakter değişince zar onayını geçersiz kılar. HP ve durum güncellemelerinden sonra yeni beceri zarları için GM onayı gerekebilir. Bu davranış korunmuştur. Karakterin diğer kaynaklardan gelen bilinçsiz durumları iyileşince silinmez. Canlandırma büyüleri ve NPC yaşam döngüsü bu paketin kapsamı dışındadır. Çoğu canavar için 2014 kurallarındaki 0 HP'de ölüm davranışı mevcut sistemde kalır.

Kurallar için [2014 temel savaş kuralları](https://www.dndbeyond.com/sources/dnd/basic-rules-2014/combat) esas alınmıştır.

## Test

İlk CI çalışmasında PR #11 fikstüründe yarım kalmış bir SQL ifadesi vardı. PR #11'in güncel sürümünde bu düzeltildiği için testler güncel S-02 fikstürünü kullanır. PR #11 dosyaları bu çalışmada değiştirilmedi.

`node --test death2014/bridge.test.cjs` adaptörü sınar. `node death2014/html-check.cjs` HTML içindeki kaynak eşleşmesini ve betik sözdizimini doğrular. CI, yalnız geçici PostgreSQL üzerinde S-02 fikstürünü ve migration dosyalarını uygular. `tests.sql` geçişleri, erişim sınırlarını, makbuzları ve saati sınar. `concurrency.cjs` aynı turun eşzamanlı okunmasını ve tek olay kaydını doğrular. Yerel SQL testleri için yalnız localhost adresli yalıtılmış bir veritabanı kullanılmalıdır.
