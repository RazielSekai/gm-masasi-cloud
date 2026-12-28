# V5 Sahne Savaşçı Bağlantısı

## Amaç

Sahne haritasındaki görsel bir varlığın gerçek V5 karşılaşma savaşçısına bağlanmasını sağlar. Görsel varlık kimliği (`e-1`, `e-2` gibi) değişmez; isteğe bağlı `actorId` alanı sunucu tarafından doğrulanmış savaşçı kimliğini taşır.

## JSON sözleşmesi

Bir oyuncu tokenı:

```json
{
  "id": "e-1",
  "kind": "pc",
  "name": "Raziel",
  "x": 5,
  "y": 6,
  "actorId": "16400000-0000-4000-8000-000000000001"
}
```

Bir NPC tokenı:

```json
{
  "id": "e-2",
  "kind": "enemy",
  "name": "Goblin İzci",
  "x": 8,
  "y": 6,
  "actorId": "npc:goblin-scout"
}
```

Sahnenin `meta.combatEncounterId` alanı bu bağlantıların hangi etkin karşılaşmaya ait olduğunu gösterir. Bağlantısız dekoratif sahneler bu alanı ve `actorId` kullanmak zorunda değildir; eski sahne JSON'ları geçerli kalır.

## Yetki ve doğrulama

- GM editörü `s02_scene_actor_roster_v1` ile yalnızca etkin karşılaşmanın sunucu tarafı `combatant_states` listesini alır.
- İsim, tür ve kimlik seçimi kullanıcı tarafından elle yazılmaz; liste içinden seçilir.
- `s02_scene_save_v1` sahneyi kaydederken veritabanı tetikleyicisi bağlı her `actorId` değerini aynı oda ve etkin karşılaşmanın savaşçı kaydıyla karşılaştırır.
- Oyuncu savaşçıları yalnızca `pc`; NPC savaşçıları `ally`, `neutral` veya `enemy` türüne bağlanabilir. Nesneler savaşçıya bağlanamaz.
- Aynı savaşçı aynı sahnede iki tokena bağlanamaz.
- Sahne başka bir karşılaşma için hazırlanmışsa eski `combatEncounterId` kabul edilmez.
- Ortak `s02_scene_read_v1` oyuncu projeksiyonu `actorId` ve `meta.combatEncounterId` alanlarını sunucu tarafında ayıklar; bunlar doğrudan RPC yanıtında da yer almaz.
- GM editörü bağlantıları yalnızca GM anahtarı doğrulayan `s02_scene_read_gm_v1` üzerinden okur; savaşçı listesi de `s02_scene_actor_roster_v1` ile GM'ye özeldir.

## Bu aşamanın kapsamı

Bu sözleşme harita varlığı ile gerçek savaşçı kimliği arasında yetkili köprü kurar. Saldırı menzili, Erişim, Fırlatma, yakın mesafe menzilli saldırı dezavantajı veya hareket eylemi henüz hesaplanmaz. Bu kurallar, sahne geometrisinin kare ölçeği ve 2014 mesafe/çapraz kare davranışı ayrı kabul testleriyle doğrulandıktan sonra Combat Owner'a bağlanmalıdır.
