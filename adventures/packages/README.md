# Sürümlü macera paketleri

Bu dizin, doğrulanmış macera paketlerinin kaynak dosyalarını taşır. Her paket sürümü ayrı ve değiştirilemez bir JSON dosyasıdır.

## Dosya düzeni

```text
adventures/
  catalog.v1.json
  packages/
    <package-id>/
      <major>.<minor>.<patch>.json
```

Örnek yol biçimi:

```text
packages/kuzey-yolu/1.0.0.json
```

Dosyanın içindeki `package_id` ve `package_version`, katalog girdisi ve dosya yoluyla birebir aynı olmalıdır. Katalog yolu serbestçe seçilmez; doğrulayıcı yolu kimlik ve sürümden yeniden üretir. Böylece `../` veya alternatif kaynak yolu kullanılamaz.

## Katalog durumları

- `draft`: çalışma ve inceleme aşamasındadır; oda ataması için yüklenemez.
- `published`: tam kimlik ve sürümle güvenilir sunucu akışından seçilebilir.
- `retired`: yeni oda atamalarında kullanılamaz. Önceden atanmış odaların veritabanındaki sürümlü kopyası etkilenmez.

Katalog girdisinin şekli:

```json
{
  "package_id": "kuzey-yolu",
  "package_version": "1.0.0",
  "status": "draft",
  "path": "packages/kuzey-yolu/1.0.0.json"
}
```

Henüz gerçek ve gözden geçirilmiş bir macera paketi bu dala eklenmedi. Bu nedenle `catalog.v1.json` başlangıçta bilerek boş bırakılmıştır. Dosya yolu örneği yalnızca biçimi anlatır; yayımlanmış içerik değildir.

## Sürümleme kuralları

1. Paket içeriğinde yayımlanmış bir sürümü değiştirme. Her içerik değişikliği yeni bir SemVer sürümü ve yeni dosya yolu gerektirir.
2. Katalogda aynı `package_id + package_version` çifti bir kez bulunabilir.
3. Yayımlama, içerik ve mekanik incelemesi tamamlandıktan sonra `status` değerinin `published` yapılmasıyla gerçekleşir.
4. Eski sürümleri silmek veya yeniden kullanmak yerine `retired` olarak işaretle. Veritabanına kaydedilmiş paketler zaten ayrıca değiştirilemezdir.
5. Paket dosyasını `supabase/functions/_shared/adventure-package.v1.ts` doğrulayıcısından geçirmeden yayımlama.
6. Paket kaynağını sunucu tarafında kullanırken dal veya etiket yerine 40 karakterlik commit SHA sabitle. Katalog ve paket aynı commit'ten okunmalıdır.

## Güven sınırı

Katalog yalnızca izin verilen paket/sürüm eşleşmesini ve kaynak yolunu tanımlar; oda seçimi yapmaz. İlk oda ataması için güvenilir sunucu akışı açık `package_id` ve `package_version` sağlamalıdır. Model, oyuncu tarayıcısı veya istemci katalog yolu, commit SHA, paket içeriği ya da oda paketi seçemez.

Kaynak yükleyicisi yalnızca `published` girdileri kabul eder, tam sürümü arar, sabit commit SHA'dan okur ve JSON içeriğini mevcut paket sözleşmesinden tekrar geçirir. Yüklenen içerik henüz veritabanına kaydedilmez; kayıt işlemi ayrı ve yetkili sunucu adımıdır.

## Gizlilik ve kaynak deposu sınırı

Bu GitHub deposu herkese açıktır. Buraya eklenen her paket JSON'u, dalı ve commit geçmişiyle birlikte herkes tarafından okunabilir. `gm_reference`, `secret_refs` veya "yalnızca GM" açıklaması bir erişim kontrolü değildir.

Bu nedenle:
- Bu katalog/kaynak yükleyicisi yalnızca kamuya açık olmasında sakınca olmayan veya GM sırları çıkarılmış paketler için kullanılmalıdır.
- GM sırları, gizli NPC niyetleri, çözülmemiş olaylar ve sürprizler içeren tam kampanya paketleri açık depoya yüklenmemelidir.
- GM'ye özel paketler, yalnızca güvenilir sunucu erişimi olan özel depoda tutulmalıdır. İstemciye veya modelin serbest metin çıktısına tam paket verilmemelidir.
- Özel paketi ilk kez `gm_adventure.packages` deposuna aktaran seed/registration akışı güvenilir sunucu bağlamında kurulmadan oda ataması yapılmamalıdır.

Kaynak paketin `gm_reference` alanı yalnızca veri kaybını önlemek için vardır; gizlilik garantisi vermez.
