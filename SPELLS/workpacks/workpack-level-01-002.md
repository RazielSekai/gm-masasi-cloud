# GM Masası — Kanonik Büyü Üretim Paketi

Kurallar: D&D 5e 2014. 2024 kuralları ve UA kullanılmayacak.
Şema: SPELLS/schema/spell.schema.1.2.0.json — şemayı değiştirme.
Hedef batch: batch_009_level_1
Kayıt sayısı: 25

## Kaynak sınırı
- Player's Handbook (2014)
- Xanathar's Guide to Everything (2017)

## Bu paketteki büyüler
- dissonant_whispers — Dissonant Whispers / Ahenksiz Fısıltılar (seviye 1, PHB s. 234; doğrudan sınıf listeleri: Bard)
- divine_favor — Divine Favor / Kutsal Lütuf (seviye 1, PHB s. 234; doğrudan sınıf listeleri: Paladin)
- earth_tremor — Earth Tremor / Toprak Sarsıntısı (seviye 1, XGE s. 155; doğrudan sınıf listeleri: Bard, Druid, Sorcerer, Wizard)
- ensnaring_strike — Ensnaring Strike / Yakalayan Darbe (seviye 1, PHB s. 237; doğrudan sınıf listeleri: Ranger)
- entangle — Entangle / Dolaşıklık (seviye 1, PHB s. 238; doğrudan sınıf listeleri: Druid)
- expeditious_retreat — Expeditious Retreat / Tez Kaçış (seviye 1, PHB s. 238; doğrudan sınıf listeleri: Sorcerer, Warlock, Wizard)
- faerie_fire — Faerie Fire / Peri Ateşi (seviye 1, PHB s. 239; doğrudan sınıf listeleri: Bard, Druid)
- false_life — False Life / Sahte Yaşam (seviye 1, PHB s. 239; doğrudan sınıf listeleri: Sorcerer, Wizard)
- feather_fall — Feather Fall / Tüy Düşüşü (seviye 1, PHB s. 239; doğrudan sınıf listeleri: Bard, Sorcerer, Wizard)
- find_familiar — Find Familiar / Hizmetkar Bul (seviye 1, PHB s. 240; doğrudan sınıf listeleri: Wizard)
- fog_cloud — Fog Cloud / Sis Bulutu (seviye 1, PHB s. 243; doğrudan sınıf listeleri: Druid, Ranger, Sorcerer, Wizard)
- goodberry — Goodberry / İyi Böğürtlen (seviye 1, PHB s. 246; doğrudan sınıf listeleri: Druid, Ranger)
- grease — Grease / Yağla (seviye 1, PHB s. 246; doğrudan sınıf listeleri: Wizard)
- guiding_bolt — Guiding Bolt / Güdücü Ok (seviye 1, PHB s. 248; doğrudan sınıf listeleri: Cleric)
- hail_of_thorns — Hail of Thorns / Diken Yağmuru (seviye 1, PHB s. 249; doğrudan sınıf listeleri: Ranger)
- healing_word — Healing Word / Şifalı Söz (seviye 1, PHB s. 250; doğrudan sınıf listeleri: Bard, Cleric, Druid)
- hellish_rebuke — Hellish Rebuke / Cehennem Azarı (seviye 1, PHB s. 250; doğrudan sınıf listeleri: Warlock)
- heroism — Heroism / Kahramanlık (seviye 1, PHB s. 250; doğrudan sınıf listeleri: Bard, Paladin)
- hex — Hex / Türkçe ad kaynakta yok (seviye 1, PHB s. 251; doğrudan sınıf listeleri: Warlock)
- hunter_s_mark — Hunter's Mark / Avcının İşareti (seviye 1, PHB s. 251; doğrudan sınıf listeleri: Ranger)
- ice_knife — Ice Knife / Buz Bıçağı (seviye 1, XGE s. 157; doğrudan sınıf listeleri: Druid, Sorcerer, Wizard)
- identify — Identify / Tanımla (seviye 1, PHB s. 252; doğrudan sınıf listeleri: Bard, Wizard)
- illusory_script — Illusory Script / Hayali Metin (seviye 1, PHB s. 252; doğrudan sınıf listeleri: Bard, Warlock, Wizard)
- inflict_wounds — Inflict Wounds / Yara Aç (seviye 1, PHB s. 253; doğrudan sınıf listeleri: Cleric)
- jump — Jump / Zıpla (seviye 1, PHB s. 254; doğrudan sınıf listeleri: Druid, Ranger, Sorcerer, Wizard)

## 1. seviye erişim denetimi — bağlayıcı sınır

- Ayrı araştırma kaynağı: `research/level-01-access-audit` dalı, `SPELLS/inventory/level-01-access-audit-matrix.1.0.0.json`.
- Matris durumu: `research_audit_not_canonical_access_records`; kanonik şema veya onaylanmış erişim kayıtları değildir.
- `access[]` alanında yalnızca envanterdeki `source_class_list_ids` doğrudan sınıf-listesi üyeliğini aynen koru.
- Alt sınıf, feat, ırk, Magical Secrets, expanded list veya başka feature-derived erişimleri `access[]` içine ekleme. Bunları yalnızca ayrı denetim matrisi referansı olarak not et.
- `SPELLS/access-features.json` mevcut hâliyle cantrip kapsamlıdır; 1. seviye büyüler için orada olmayan feature kayıtları veya `feature_id` uydurma.
- Denetim matrisini değiştirme. Bu işin kapsamı mekanik kanonik kayıt üretimidir; feature-access entegrasyonu ayrı iş olarak kalır.

## Yapılacak iş

1. Her büyünün birincil 2014 kural kaynağını ve belirtilen sayfayı esas al. Kanguen 5eTürkçe 1.44.0 yalnızca Türkçe ad/metin karşılaştırması içindir; mekaniklerde birincil kaynağın yerine geçmez.
2. Her kaydı tam olarak 1.2.0 şemasındaki 20 üst düzey alanla üret. Ek alan ekleme veya şemayı değiştirme.
3. effects içindeki mekanik etkileri kaynak metne göre ayrı ve anlamlı kayıtlara böl. automation ile effect_id eşleşmesini koru; otomatikleştirilemeyen adımları manual_steps içinde açıkça bırak.
4. access alanında doğrudan sınıf listelerini envanterdeki source_class_list_ids ile tam eşleştir. Yukarıdaki 1. seviye erişim sınırına uy; feature-derived erişimi access[] içine yazma.
5. Her alan için tam 20 anahtarlı field_status_map ekle. inferred veya unknown olan alanları gizleme; kaydın status değerini needs_review yap. Birincil kaynakla çelişki varsa errata_conflict veya unresolved kullan ve not düş.
6. Kaynaklarda birincil kural kitabı, sayfa, çeviri referansı ve geçerli düzeltmeler ayrı ayrı belirtilsin. Kaynakta bulunmayan sayfa, URL veya kanıt uydurma.
7. Yalnızca aşağıdaki biçimde bir JSON batch üret: ruleset, schema_version, batch_id, batch_scope, record_count, source_boundary ve spells. Açıklama raporunu JSON'a karıştırma.

Çıktı yolu: SPELLS/batches/batch-009-level-1.json

Bu iş paketindeki büyüleri eksiksiz üret. Bir büyü hakkında kaynak kanıtı yetersizse tahminle tamamlamak yerine inceleme durumuna al. Bir kayda özgü belirsizlik diğer kayıtların üretimini durdurmasın.
