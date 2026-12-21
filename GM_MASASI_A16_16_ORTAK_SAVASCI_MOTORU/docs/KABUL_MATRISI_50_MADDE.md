# Kabul Matrisi — 50 Madde (gerçek test çıktısından otomatik üretildi)

Kaynak: `test-output/02_otomatik_testler_spec.txt` (node --test, spec raporlayıcı). Her satır, ilgili testin GERÇEK çalıştırma sonucudur.

**Önemli sınır:** "GEÇTİ", testlerin **saf motor + adapter + bellek içi RPC referans modeli** üzerinde geçtiği anlamına gelir. F ve G bölümündeki sunucu davranışları (idempotency, revizyon, atomiklik, yetki) için kullanılan RPC modeli **SQL değildir**; SQL bu ortamda çalıştırılamadı (bkz. devir raporu §9 ve §10). #48 için SQL tarafında yalnızca *statik inceleme* yapılmıştır.

| # | Aile | Madde (test başlığı) | Sonuç |
|---|------|----------------------|-------|
| 01 | A · Veri modeli ve kimlik | Geçerli npc:orc-raider-01 kaydı hem şema hem motor doğrulamasından geçer; örnek olaylar da geçerli | GEÇTİ |
| 02 | A · Veri modeli ve kimlik | Aynı odada npc:orc-raider-01 ve npc:orc-raider-02 birlikte bulunabilir | GEÇTİ |
| 03 | A · Veri modeli ve kimlik | Aynı odada aynı actorId ikinci kez eklenemez | GEÇTİ |
| 04 | A · Veri modeli ve kimlik | Aynı actorId başka odada çakışmaz; odalar tam izole (Can/revizyon bağımsız) | GEÇTİ |
| 05 | A · Veri modeli ve kimlik | Geçersiz kayıtlar reddedilir (şema + motor); şemanın ifade edemediği alanlar arası kurallar motor tarafından yakalanır | GEÇTİ |
| 06 | A · Veri modeli ve kimlik | gm_memory.npcs içindeki lore NPC otomatik savaşçıya dönüşmez; stat bloğu olmadan kayıt oluşturulamaz | GEÇTİ |
| 07 | A · Veri modeli ve kimlik | hostile/aware bilgisi açık veriden gelir; isim veya çağrışımdan "düşman" varsayılmaz | GEÇTİ |
| 08 | A · Veri modeli ve kimlik | actorId savaş sırasındaki girişle bire bir bağlanır; initiative savaşçı kaydına KOPYALANMAZ | GEÇTİ |
| 09 | B · Hedef çözümleme | Oyuncu hedefi odadaki gerçek oyuncu UUID'siyle çözülür; kayıt savaşçı tablosuna kopyalanmaz, oyuncu kaydına yazılmaz | GEÇTİ |
| 10 | B · Hedef çözümleme | Savaşçı hedefi yalnızca AYNI odada çözülür | GEÇTİ |
| 11 | B · Hedef çözümleme | Bulunamayan/başka odadaki hedef reddedilir; ad veya serbest metin ile eşleştirmeye düşülmez | GEÇTİ |
| 12 | B · Hedef çözümleme | targetName kalıcı kimlik DEĞİLDİR: yalnızca ad içeren veya ad eklenmiş hedef başvuruları reddedilir | GEÇTİ |
| 13 | B · Hedef çözümleme | Oyuncu karakteri ortak savaşçı tablosuna kopyalanamaz; yinelenen kimlikler reddedilir | GEÇTİ |
| 14 | C · Hasar eşitliği | Normal fiziksel hasar: savunmasız hedefte miktar aynen düşer (A16.15 ile eşit) | GEÇTİ |
| 15 | C · Hasar eşitliği | Hasar türüne direnç: aşağı yuvarlanarak yarıya iner (1→0, 7→3, 9→4, 25→12) | GEÇTİ |
| 16 | C · Hasar eşitliği | Hasar türüne bağışıklık: sıfır hasar; Can/Geçici Can değişmez, durum "no_change", yanlış hasar olayı yok | GEÇTİ |
| 17 | C · Hasar eşitliği | Hasar türüne zaafiyet: iki kat hasar | GEÇTİ |
| 18 | C · Hasar eşitliği | Aynı türe hem direnç hem zaafiyet varsa birbirini götürür (tam miktar) | GEÇTİ |
| 19 | C · Hasar eşitliği | Büyülü/büyüsüz ayrımı: büyüsüz silah direnci yalnızca büyüsüz hasarı yarıya indirir | GEÇTİ |
| 20 | C · Hasar eşitliği | Aynı uygulamada farklı hasar türleri ayrı ayrı değerlendirilir (dizi ve ardışık uygulama A16.15 ile eşit) | GEÇTİ |
| 21 | C · Hasar eşitliği | Hasar önce Geçici Can'ı tüketir; kalan miktar gerçek Can'dan düşer | GEÇTİ |
| 22 | C · Hasar eşitliği | Geçici Can hasarı tamamen karşılıyorsa Can değişmez; ölüm/sıfır-Can/Can-hasar olayı üretilmez | GEÇTİ |
| 23 | C · Hasar eşitliği | İyileştirme maksimum Can'ı aşamaz (A16.15 ile eşit) | GEÇTİ |
| 24 | C · Hasar eşitliği | Yeni Geçici Can mevcut Geçici Can ile TOPLANMAZ; yüksek olan korunur (A16.15 ile eşit) | GEÇTİ |
| 25 | D · Durum ve süre | condition_add: doğru hedefe, doğru kaynak/uygulama zamanı/round/süre bilgisiyle koşul ekler | GEÇTİ |
| 26 | D · Durum ve süre | Hedefin koşula bağışıklığı varsa koşul uygulanmaz; sonuçta "blocked" ve bildirim ile raporlanır | GEÇTİ |
| 27 | D · Durum ve süre | Aynı eventId tekrar gelirse koşul ikinci kez eklenmez (ledger ile already_applied) | GEÇTİ |
| 28 | D · Durum ve süre | condition_remove yalnızca belirtilen koşulu kaldırır; bulunamazsa no_change | GEÇTİ |
| 29 | D · Durum ve süre | turn_started/turn_ended yalnızca endActorId eşleştiğinde sona erdirir; başka aktörün turu tüm NPC durumlarını bitirmez | GEÇTİ |
| 29b | D · Durum ve süre | round_started: yalnızca appliedRound+amount eşiğinde sona erer; round sayacı geriye gitmez | GEÇTİ |
| 30 | D · Durum ve süre | Oyun saati süresi YALNIZCA game_time_seconds artışıyla biter; cihaz saatine bakılmaz | GEÇTİ |
| 31 | D · Durum ve süre | Kurtarmayla biten koşul: ability/DC/tekrar zamanı/başarıda sona erme kuralı saklanır; bekleyen kurtarma raporlanır | GEÇTİ |
| 32 | D · Durum ve süre | effect_expired ve combat_ended olayları tekilleştirilir (ledger) ve doğal olarak idempotenttir | GEÇTİ |
| 33 | E · Bileşik eşya sonuçları | Başarısız kurtarma sonucu damage_and_condition: hasar + koşul TEK atomik güncellemede; tek olay, tek ledger kaydı | GEÇTİ |
| 34 | E · Bileşik eşya sonuçları | Başarılı kurtarmada A16.15'in ürettiği hasar politikası uygulanır; koşul eklenmez | GEÇTİ |
| 35 | E · Bileşik eşya sonuçları | Koşul bağışıklığı hasar almaya engel olmadan YALNIZCA koşul kısmını engeller (ve tersi: hasar bağışıklığı koşulu engellemez) | GEÇTİ |
| 36 | E · Bileşik eşya sonuçları | damage + condition_add iki FARKLI eventId ile de gelse aynı eylem (actionRunId) için tekrarlı uygulama engellenir | GEÇTİ |
| 37 | E · Bileşik eşya sonuçları | healing/temporary_hp/condition_add/condition_remove/apply_effect aynı hedef yönlendirme katmanını kullanır (savaşçı→apply RPC, oyuncu→mevcut A16.15 yolu) | GEÇTİ |
| 38 | F · Olay bütünlüğü ve eşzamanlılık | eventId olmayan/boş/boşluk olan istek reddedilir; Date.now() ile kimlik ÜRETİLMEZ | GEÇTİ |
| 39 | F · Olay bütünlüğü ve eşzamanlılık | Aynı oda + aynı eventId iki kez gelirse etki YALNIZCA bir kez uygulanır; ikincisi önceki sonucu döndürür | GEÇTİ |
| 40 | F · Olay bütünlüğü ve eşzamanlılık | Başka odanın eventId'si bu odadaki olayı ETKİLEMEZ (ledger oda bazlıdır); roomCode uyuşmazlığı reddedilir | GEÇTİ |
| 41 | F · Olay bütünlüğü ve eşzamanlılık | Eski expectedRevision reddedilir (stale_revision); sessiz üzerine yazma YOK; yeniden deneme tükenirse açık hata | GEÇTİ |
| 42 | F · Olay bütünlüğü ve eşzamanlılık | Hasar + durum + ledger tek transaction: commit öncesi hata hiçbir şeyi (HP, koşul, ledger, revizyon) değiştirmez; aynı eventId ile güvenle yeniden denenir | GEÇTİ |
| 43 | F · Olay bütünlüğü ve eşzamanlılık | İki eşzamanlı farklı hasar olayı kilit/revizyon ile kayıpsız birikir | GEÇTİ |
| 44 | G · Savaş sırası ve güvenlik | gm_memory.combat TEK otoritedir: adapter yalnızca okur, hiçbir snapshot/savaş verisini değiştirmez, savaş yazan RPC çağırmaz | GEÇTİ |
| 45 | G · Savaş sırası ve güvenlik | Savaşçı kaydında round/turnIndex/currentActorId/turnId/initiative için ALTERNATİF kaynak yoktur (şema, motor ve sunucu) | GEÇTİ |
| 46 | G · Savaş sırası ve güvenlik | Combatant oluşturma/stat bloğu/disposition/farkındalık değişikliği YALNIZCA GM anahtarıyla; üye bunu olay yoluyla da yapamaz | GEÇTİ |
| 47 | G · Savaş sırası ve güvenlik | Oda üyesi yalnızca yetkilendirilmiş mekanik olayı uygulayabilir; başka odaya/yetkisiz okumaya erişemez | GEÇTİ |
| 48 | G · Savaş sırası ve güvenlik | Mevcut yetkilendirme deseni korunur: RPC argüman adları A16.15 ile aynı; SQL statik incelemesi (yetki-önce, REVOKE/GRANT, RLS, search_path) geçer | GEÇTİ |
| 49 | G · Savaş sırası ve güvenlik | Savaşçı eklemek TEK BAŞINA savaşı başlatmaz; savaş başlatma kuralı partiden haberdar + düşman NPC ister | GEÇTİ |
| 50 | G · Savaş sırası ve güvenlik | Savaş sırası en çok 24 aktör: 25. aktör kural ihlalidir; sırada olmayan pasif NPC otomatik girişimci olmaz | GEÇTİ |

## Matris dışı ek testler (aynı çalıştırma)

| Test | Sonuç |
|------|-------|
| Şema doğrulayıcı öz-sınaması: kullanılan her anahtar sözcük için olumlu ve olumsuz vektörler | GEÇTİ |
| Şema revizyonları (R1–R5) yalnızca belgelenen toplamsal/gevşetici farklardır; orijinal anlamlar korunur | GEÇTİ |
| Geriye uyumluluk: ORİJİNAL şemaya göre geçerli her belge revize şemada da geçerli (kayıt + 3 örnek olay) | GEÇTİ |
| Diferansiyel fuzz (5000 tohumlu mutasyon): şema doğrulayıcısı ile motor doğrulayıcısı aynı kararı verir (yalnızca belgelenen alanlar-arası kurallar hariç) | GEÇTİ |
| Diferansiyel fuzz (4000 mutasyon): olay şeması ile motor olay doğrulayıcısı aynı kararı verir; tüm 14 olay türü kapsanır | GEÇTİ |
| A16.15 alıntı bütünlüğü ve kaynak SHA-256 kaydı | GEÇTİ |
| Hazırlık: A16.15 alıntıları kurcalanmamış ve motor savunma eşlemesi A16.15 biçimiyle aynı | GEÇTİ |
| Altın vektörler (561): motor sonucu A16.15 gerçek çıktısıyla BİRE BİR aynı (tüm ayrıntı alanları dahil) | GEÇTİ |
| Canlı referans: 4000 rastgele (tohumlu) savunma × olay kombinasyonu A16.15 ile birebir aynı | GEÇTİ |
| Oyuncu gölgesi parite: 3000 rastgele sonuç (damage/damage_and_condition/healing/temporary_hp) Can & Geçici Can eşit | GEÇTİ |
| Sıfır Can politikaları: dead / unconscious / defeated / death_saves / manual açıkça seçilir; sistem otomatik ölüm VARSAYMAZ | GEÇTİ |
| Saflık: girdi nesneleri (dondurulmuş) değiştirilmez; Date.now/Math.random çağrılmaz | GEÇTİ |
| Ek [G] Saat olayları: aynı snapshot farkı her istemcide AYNI eventId'leri üretir ve çok istemcili tekrar ledger ile engellenir; bekleyen kurtarmalar çağırana döner | GEÇTİ |
| SQL aracı mutasyon: search_path sabitlemesi kaldırıldı → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: PUBLIC'e EXECUTE verildi → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: anon için tablo politikası eklendi → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: RLS kapatıldı → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: tabloya doğrudan GRANT eklendi → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: yıkıcı komut eklendi → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: dinamik SQL eklendi → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: yer tutucu fail-open yapıldı (return) → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: doğrulanmamış tabloya (dnd_rooms) başvuru → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: tabloya yetkiden ÖNCE erişim → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: revizyon karşılaştırması NULL-güvensiz yapıldı → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: parantez dengesi bozuldu → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: if/end if dengesi bozuldu → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: PUBLIC REVOKE'u kaldırıldı → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: dahili fonksiyona anon GRANT verildi → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: actorId CHECK kısıtı kaldırıldı → araç KALMALI | GEÇTİ |
| SQL aracı mutasyon: fonksiyon adı mevcut nesneyle çakışacak biçimde (_v1 yok) → araç KALMALI | GEÇTİ |
| SQL aracı: GUARD kaldırılırsa dağıtılabilir durum açıkça raporlanır (GUARDED=False) | GEÇTİ |
| Migration dosyası: PROPOSED / NOT DEPLOYABLE başlığı ve [DOĞRULA-n] işaretleri mevcut; supabase/migrations/ altında DEĞİL | GEÇTİ |
| Model ↔ SQL eşliği: tekrar-koruma anahtarı türetmesi motor, sunucu modeli ve SQL metninde aynı kuralı izler | GEÇTİ |
| Regresyon: damage_and_condition eylemi AYNI eventId ile yeniden gönderilirse tekrar uygulanmaz (probe → already_applied) | GEÇTİ |
| Regresyon: condition_add eylemi AYNI eventId ile yeniden gönderilirse tekrar uygulanmaz (probe → already_applied) | GEÇTİ |
| Regresyon: apply_effect eylemi AYNI eventId ile yeniden gönderilirse tekrar uygulanmaz (probe → already_applied) | GEÇTİ |
| Regresyon: temporary_hp eylemi AYNI eventId ile yeniden gönderilirse tekrar uygulanmaz (probe → already_applied) | GEÇTİ |
| Regresyon: gerçek (tekrar OLMAYAN) yerel ret → probe "not_applied" döner, ledger'a/kayda HİÇBİR şey yazılmaz, yerel ret aynen iletilir | GEÇTİ |
| Regresyon: yetkisiz çağıran probe ile bile bilgi alamaz; SQL metninde probe dalı yazma yapmadan döner | GEÇTİ |
| Etkin etki "grants": süresi dolana kadar direnç/bağışıklık verir, dolunca kaldırır (A16.15 etkin bonus semantiği) | GEÇTİ |
| Etki → bağlı koşullar: conditionsAdd etkiyle birlikte biter; conditionsOnExpire 6 sn koşul ekler; bilinmeyen anahtarlar yalnızca saklanır ve bildirilir | GEÇTİ |
| Kaynaklar: turn_start/round_start sıfırlanır (yalnızca ilgili aktörün turunda); diğer sıfırlamalar otomatik DEĞİL | GEÇTİ |
| Süre ayrıştırma ve eşya sonucu süre önceliği | GEÇTİ |
| Ad çözümleme: 15 koşulun Türkçe/İngilizce/büyük-küçük harf/aksan varyantları; hasar türü takma adları | GEÇTİ |
| Hata yolları: hedef uyuşmazlığı, çıkarılmış hedef, geçersiz kayıt/olay, bilinmeyen sonuç türü; hiçbirinde ledger kaydı veya değişiklik yok | GEÇTİ |
| Determinizm: aynı girdi → aynı çıktı; olay sırası ledger ile tutarlı; 1000 ardışık olay sonrası kayıt geçerli kalır | GEÇTİ |
| Savaş sırası bilgisi olmadan da çalışır; sıradaki aktör bulunamazsa uzun süren tarafta güvenli varsayım yapılır | GEÇTİ |
| Tarayıcı benzeri yükleme (UMD, module/require YOK): window.GMCombatantEngineV1 ve window.GMCombatantA16AdapterV1 tanımlanır ve çalışır | GEÇTİ |
| Saflık: motor ve adapter ağ/DOM/depolama/saat/rastgelelik/Supabase API'si KULLANMAZ | GEÇTİ |
| Entegrasyon örneği: demo-node.js hatasız çalışır ve tekrar gönderimi idempotent gösterir | GEÇTİ |
| Kabul matrisi kapsaması: #01…#50 maddelerinin her biri için en az bir test başlığı vardır (ve yinelenmez) | GEÇTİ |
| Paket bütünlüğü: zorunlu teslimat dosyaları mevcut ve JSON dosyaları geçerli | GEÇTİ |

**Özet:** matriste 51/51 satır GEÇTİ (50 madde + 1 ek alt satır #29b); matris dışı 52 test; toplam 103 test, 0 başarısız.
