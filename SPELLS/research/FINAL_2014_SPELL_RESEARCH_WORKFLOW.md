# Nihai 2014 büyü araştırma ve typed-effect üretim hattı

**Tarih:** 2026-12-23  
**Ruleset:** D&D 5e 2014 only  
**Kanonik schema:** 1.2.0 — değiştirilmeyecek  
**Araç:** SPELLS/tools/spell_batch_builder.py (tek giriş noktası)  
**Araştırma motoru:** SPELLS/tools/spell_research_engine.py

Bu hat, araştırma işini ortadan kaldırdığını iddia etmez. Tekrar eden kaynak indirme, hash kontrolü, sayfa eşleştirme, typed-effect nesne iskeleti, JSON Schema denetimi ve effect/automation eşlemesini makineye devreder. Kural yorumunu, ilgili cümlelerin uygulanmasını ve nihai doğruluğu araştırmacı üstlenir.

## 1. Kaynak politikası

Kaynak güveni şu sırayla ele alınır:

1. İlgili büyünün basılı 2014 PHB/XGE/SCAG birincil metni.
2. İlgili kitabın resmi errata'sı ve güncel konsolide düzeltme sayfası.
3. Wizards'ın resmi Sage Advice Compendium rulings'i; yalnız doğrudan ilgili olduğunda.
4. SRD 5.1 — CC-BY-4.0; yalnız SRD gerçekten bu büyü ve kuralı kapsıyorsa.
5. Kanguen 5eTürkçe 1.44.0 — Türkçe metin ve katalog ipucu; birincil kaynak veya resmi errata yerine geçmez.

Resmi belge snapshot'ları SHA-256 ile registry'de pinlenmiştir. İçerik değişirse araç durur. Güncel resmi kaynak sürümü incelendikten sonra registry hash'i ve last_hash_verified alanı bilinçli olarak güncellenir. --force hash uyuşmazlığını aşmak için kullanılmaz.

## 2. Bir ortamı hazırlama

Repository root'undan:

~~~bash
python -m pip install -r SPELLS/tests/requirements-validation.txt
python -m pip install -r SPELLS/tools/requirements-source-research.txt

python SPELLS/tools/spell_batch_builder.py fetch-kanguen
python SPELLS/tools/spell_batch_builder.py audit-kanguen
python SPELLS/tools/spell_batch_builder.py audit-hydration

python SPELLS/tools/spell_batch_builder.py research fetch-authorities
~~~

İlk üç komut Kanguen kaynak dosyalarını ve 460 kayıtlık katalog kapsamını denetler. research fetch-authorities, Wizards'ın PDF kaynaklarını ve D&D Beyond'un güncel konsolide HTML sayfalarını indirir; her dosyanın SHA-256 ve Git blob SHA değerini raporlar. İndirilen PDF, HTML ve çıkarılan metinler sadece SPELLS/workpacks/cache/ altında tutulur; Git'e eklenmez.

## 3. Batch hazırla ve Kanguen seed et

~~~bash
python SPELLS/tools/spell_batch_builder.py list --level 1
python SPELLS/tools/spell_batch_builder.py prepare --level 1 --batch-id batch-011-level-1 --size 8
python SPELLS/tools/spell_batch_builder.py hydrate --input SPELLS/workpacks/drafts/batch-011-level-1.draft-batch.json --output SPELLS/workpacks/drafts/batch-011-level-1.kanguen-seeded.json
~~~

Hydration; Türkçe ad/açıklama, kullanım süresi, temel menzil/alan, V/S/M, materyal maliyeti/tüketimi, duration, concentration, ritual, level/school ve varsa higher-level metnini kaynağın SHA'sı doğrulanmış Kanguen JSON'undan seed eder. Güvenli tek-alan eşlemesi yapılamayan özel/çoklu biçimler TODO kalır.

Bu alanlar inferred durumundadır. Kanguen çevirisi PHB/XGE/SCAG kural metninin kanıtı değildir.

## 4. Resmi errata, Sage Advice ve SRD taraması

~~~bash
python SPELLS/tools/spell_batch_builder.py research audit-authorities --input SPELLS/workpacks/drafts/batch-011-level-1.kanguen-seeded.json --output SPELLS/workpacks/drafts/batch-011-level-1.authority-audit.json

python SPELLS/tools/spell_batch_builder.py research apply-authority-audit --input SPELLS/workpacks/drafts/batch-011-level-1.kanguen-seeded.json --audit SPELLS/workpacks/drafts/batch-011-level-1.authority-audit.json --output SPELLS/workpacks/drafts/batch-011-level-1.authority-seeded.json
~~~

Audit, büyünün envanterdeki birincil kitap koduna uygun PHB/XGE/SCAG errata PDF'sini, mevcut PHB/XGE konsolide sayfasını, güncel Sage Advice sayfasını, Sage Advice v2.7 PDF'sini ve SRD 5.1'i arar. Bulduğu her yeri PDF sayfası veya web kaynağı + SHA ile kaydeder.

apply-authority-audit, resmi kaynak satırlarını ekler. PDF ve güncel HTML ayrı errata kaynakları olarak kaydedilir. Bu işlem kural değişikliğini kendiliğinden uygulamaz ve büyüyü verified yapmaz.

**No direct-name match = errata yok demek değildir.** Genel hüküm, yeniden basım düzeltmesi veya büyü adını anmayan kural etkisi bulunabilir. Arama sonucu yalnız araştırma adayıdır; ilgili sayfa ve bağlam insan tarafından incelenmelidir.

## 5. Basılı birincil kitap sayfasını doğrula

PHB/XGE/SCAG kitabının yasal yerel PDF kopyası araştırmacının makinesinde bulunmalıdır. Bu PDF GitHub'a veya PR'a yüklenmez.

Örnek PHB:

~~~bash
python SPELLS/tools/spell_batch_builder.py research index-primary --book PHB --pdf "C:\DND\Player-Handbook-2014.pdf" --printing "PHB 2014, sahip olunan baskının tanımı"
~~~

Kullanıcı PDF'sinin metin katmanı okunur. Araç her PDF sayfasını yerel gizli cache'e indeksler ve dosyanın SHA-256/Git blob SHA değerini yazar. Altbilgiden basılı sayfa tespiti bir adaydır. Basılı numaralandırma PDF sayfa indeksinden farklıysa ve fark kontrol edilebiliyorsa --printed-page-offset verilebilir; aksi halde tahmin yürütülmez.

Batch için aday eşleşmeleri çıkar:

~~~bash
python SPELLS/tools/spell_batch_builder.py research audit-primary --input SPELLS/workpacks/drafts/batch-011-level-1.authority-seeded.json --output SPELLS/workpacks/drafts/batch-011-level-1.primary-page-audit.json
~~~

Araştırmacı belirtilen PDF sayfasını gerçekten açıp büyünün **birincil kural girişi** olduğunu denetler. Yalnız başlığın sayfada bulunması yeterli değildir.

İnsan sayfayı inceledikten sonra kaynak satırını açıkça onaylar:

~~~bash
python SPELLS/tools/spell_batch_builder.py research attest-primary --input SPELLS/workpacks/drafts/batch-011-level-1.authority-seeded.json --spell-id magic_missile --book PHB --printed-page 257 --pdf-page 274 --confirm-page-inspected --output SPELLS/workpacks/drafts/batch-011-level-1.primary-attested.json
~~~

Yukarıdaki --pdf-page örnek amaçlıdır; audit-primary raporundaki gerçek PDF sayfa numarasıyla değiştirilmelidir. Normalde --printed-page envanter locator'ıyla uyuşmalıdır. Gerçek incelenen baskıdaki sayfa farklıysa, yalnızca baskı/yeniden basım farkı manuel doğrulandıktan sonra --allow-page-override eklenebilir; araç hem inventory locator'ını hem gerçek sayfayı REVIEW notuna yazar. Onay komutu ancak özel PDF index'inde başlık ve basılı sayfa adayı eşleşirse çalışır; primary source satırına PDF SHA'sını ve gerçek basılı sayfayı ekler. Kayıt needs_review kalır; bu onay errata veya effect yorumunun onayı değildir.

PDF taranmış/görüntü tabanlıysa veya metin çıkarılamıyorsa araç sessizce OCR yapmaz. Okunabilir, metin katmanlı bir PDF sağlanmalı veya sayfa manuel incelenip kanıt açıkça kaydedilmelidir.

## 6. Kaynak + mekanik araştırma dosyasını birleştir

~~~bash
python SPELLS/tools/spell_batch_builder.py research research-dossier --input SPELLS/workpacks/drafts/batch-011-level-1.primary-attested.json --authority-audit SPELLS/workpacks/drafts/batch-011-level-1.authority-audit.json --output SPELLS/workpacks/drafts/batch-011-level-1.research-dossier.json
~~~

Dossier her büyü için:
- birincil kitap ve envanter sayfa locator'ı;
- Kanguen snapshot kimliği ve çeviri adı;
- hasar türü, kurtulma zarı, direnç/bağışıklık ve karşılaştırmalı kontrol etiketleri;
- mevcut canonical batch'lerden aynı effect türüne ait örneklerin kimlikleri ve yapı anahtarları;
- errata/Sage Advice/SRD eşleşmeleri;
- elle cevaplanması gereken araştırma soruları

sunar. Kanguen etiketleri typed effect değildir; örneğin hasar etiketi tek başına spell attack, otomatik isabet veya kurtulma zarı anlamına gelmez. Magic Missile bu ayrımın önemli karşı örneğidir.

## 7. Typed effect yazımı: tarif seç, kanıtlı parametreleri ver, doğrula

~~~bash
python SPELLS/tools/spell_batch_builder.py research effect-recipes
~~~

Tarifler schema 1.2.0 kind, trigger, target, save, attack, damage, bonus, movement, area, duration, choices, scaling ve constraints alanlarına göre hazırlanır. Örnek aileler: spell attack + damage, save-half, save-no-damage, otomatik/direct damage, healing, temporary HP, AC, speed, resistance/immunity, condition, forced movement, summon, illusion, communication, object/terrain ve light.

Her büyü için tarif seçimi araştırmacı kararıdır. params dosyasında:
- effect_id;
- source_ids (büyünün primary_rule source ID'si);
- tam target;
- her effect için açık trigger.event_type, actor_role ve activation;
- tarifin zorunlu typed alanları ve tüm sayısal/kural değerleri

açıkça verilmelidir. Araç zar, hasar, hedef sayısı, kurtulma sonucu, tetikleyici, süre veya scaling tahmin etmez.

Tek effect için:

~~~bash
python SPELLS/tools/spell_batch_builder.py research compose-effect --input SPELLS/workpacks/drafts/batch-011-level-1.primary-attested.json --spell-id magic_missile --recipe direct_damage --params SPELLS/workpacks/drafts/magic-missile-effect-01.params.json --output SPELLS/workpacks/drafts/batch-011-level-1.effects-01.json
~~~

Önerilen yöntem, batch'teki **bütün büyülerin bütün effect'lerini tek params dosyasında** tanımlamaktır. Dosya spells[] listesi taşır; her grup spell_id ve o büyünün effects[] listesini, her effect ise kendi recipe değerini içerir. Araç tüm büyüler için nesneleri bellekte kurar, her birini 1.2.0 JSON Schema'dan geçirir ve ancak hepsi başarılıysa tek çıktı üretir:

~~~bash
python SPELLS/tools/spell_batch_builder.py research compose-effects --input SPELLS/workpacks/drafts/batch-011-level-1.primary-attested.json --params SPELLS/workpacks/drafts/batch-011-level-1.effects.params.json --output SPELLS/workpacks/drafts/batch-011-level-1.effects-composed.json
~~~

Tek büyü için spell_id + effects[] formatı da desteklenir; eski tek-effect compose-effect komutu geriye dönük kullanılabilir. Batch-wide modda bir büyüde tek effect dahi hata verirse hiçbir çıktı dosyası yazılmaz.

Varsayılan olarak en az bir primary_rule kaynağının verified=true olması gerekir. Kaynak attestation tamamlanmadan draft üzerinde çalışmak zorunluysa --allow-unverified-source verilebilir; bu yalnız geçici taslak üretir. Nihai canonical kayda geçiş ve verified durumu için bu bayrak yeterli değildir.

Composer; target/conditions iskeletini kurar, trigger.event_type, actor_role ve activation değerlerini araştırmacıdan açıkça ister, source ID bağlantısını ve JSON Schema kontrolünü otomatik yapar. Kaynaktan anlam çıkarıp gerçek kuralı seçmez. Her effect sonrasında insan kaynak cümlesini, target, save/attack olayını, başarı/başarısızlık sonucunu, süreyi, istisnaları ve scaling'i kontrol etmelidir.

## 8. Automation eşleri ve canonical finalization

Typed effect'ler tamamlanınca:

~~~bash
python SPELLS/tools/spell_batch_builder.py scaffold-automation --input SPELLS/workpacks/drafts/batch-011-level-1.effects-composed.json --output SPELLS/workpacks/drafts/batch-011-level-1.paired.json
~~~

Araç her effect_id için automation satırı iskeleti üretir. Tier, otomatik adımlar, girdiler ve GM'nin gerçekten karar vermesi gereken manuel adımlar insan tarafından tamamlanır.

Sonra:

~~~bash
python SPELLS/tools/spell_batch_builder.py finalize --workpack SPELLS/workpacks/drafts/batch-011-level-1.authoring.json --input SPELLS/workpacks/drafts/batch-011-level-1.paired.json --output SPELLS/batches/batch-011-level-1.json
~~~

Finalizer şunları zorunlu tutar:
- schema 1.2.0 ve tam 20 üst alan;
- her alan için tek field_status_map;
- kaynaklarla tutarlı id, level, school;
- envanter ile doğrudan sınıf-listesi erişiminin tam eşleşmesi;
- primary_rule ve translation_reference rollerinin tekil olması;
- primary_rule için gerçek basılı sayfa, yerel indekslenmiş PDF Git blob SHA'sı, özel PDF SHA-256 ve PDF sayfa numarasıyla attest-primary makbuzu;
- Kanguen translation_reference için doğrulanmış snapshot blob SHA'sı;
- en az bir SHA-pinned resmî errata PDF kaynağı ve apply-authority-audit makbuzu;
- her typed effect için exact primary_rule source ID'sine bağlı tam bir compose-effects araştırma makbuzu;
- her effect için tek ve yalnız tek automation eşi;
- duplicate source/effect/automation ID olmaması;
- placeholder kalmaması;
- JSON Schema 1.2.0 geçişi.

Bu kanıt kapısı, manuel hazırlanmış JSON'un builder/research engine zincirinden geçmeden canonical batch olarak yazılmasını engeller. Araç komutlarını atlamak veya kanıt notlarını elle taklit etmek kabul edilen bir üretim yolu değildir.

Kanonik kayıtta verified yalnız bütün ilgili kaynak ve alan kanıtı tamamlandığında kullanılabilir. Kanguen hydration veya errata PDF indirme tek başına verified yapmak için yeterli değildir.

## 9. Gerçek otomasyon sınırı

Otomatik olanlar:
- sürümlenmiş resmi kaynak indirme ve hash sabitleme;
- resmi errata/Sage Advice/SRD üzerinde büyü adı aday taraması;
- yasal yerel kitap PDF'sinde sayfa/başlık eşlemesi;
- açık kullanıcı attest'iyle primary source satırını hash ve sayfaya bağlama;
- Kanguen'den tekrarlı alan seed'i ve mekanik araştırma ipuçları;
- schema-aware typed effect recipe kompozisyonu ve atomik çoklu effect üretimi;
- her effect için automation eş satırı ve bütün canonical kalite kontrolleri.

İnsan kararı olmadan otomatik yapılmayanlar:
- birincil kitap sayfasının gerçekten ilgili büyünün ilk/kanonik metni olduğuna hükmetmek;
- errata cümlesinin büyüye uygulanıp uygulanmadığını ve eski/yeni basım ilişkisini yorumlamak;
- kurtulma zarının başarı/başarısızlık sonucunu, hedef kapsamını, saldırı atışını, istisnayı veya scaling'i Kanguen metninden tahmin etmek;
- gerçek kurala dayanarak A/B/C/D automation tier'ı seçmek.

Tam PHB/XGE/SCAG kitap metni için açık, yeniden dağıtılabilir ve kapsamlı bir resmi metin kaynağı yoktur. Bu nedenle yasal yerel PDF indeksi, eksik olan birincil sayfa araştırmasını hızlandıran gerçek çözümdür; telifli kitap metnini repoya taşımak değildir.
