# Savaş Motoru 0: mekanik sağlamlaştırma devir raporu

**Teslim durumu:** GitHub'a yazılamadı (bu ortamda bağlantı yok). Dal yalnızca yereldir; PR açılmadı, main'e merge yok. Temel olarak depodaki `32137bf` değil, eldeki v0 kopyası alındı; depo klasörüyle birebir aynı olduğu doğrulanmadı.

## Düzeltilenler
- 0 Can ile ölüm ayrıldı (`status()`: conscious, unconscious, dying, stable, dead, removed).
- Bitiş politikası (proje kuralı): düşman kalmazsa parti; ayakta ya da ölüm kurtarması süren parti üyesi kalmazsa düşman kazanır.
- Ölüm kurtarmaları: dengelenince ve iyileşince sayaç sıfırlanır; kendi turunda düşen o tur zar atmaz.
- Konsantrasyon: kuyruk, olay kimliği, hasardan DC; etkisizleşince veya ölünce bozulur.
- Durumlar eylem/hareketi engeller; yerde sürünme ve ayağa kalkma.
- Girdi, durum, zar ve kimlik doğrulaması; reddedilen eylem state değiştirmez.

## Arayüz değişikliği (geriye uyumsuz)
`createCombat({ roll, verifyAuth })` → `startCombat(liste)`, `act(durum, niyet, auth)`, `chooseNpcAction(durum, id)`. Yeni GM işlemleri: `damage`, `heal`, `remove`, `ruling`.

## Açık karar
0 Can'da hasarın tamamını geçici Can emerse başarısızlık sayılıp sayılmayacağından emin değilim; motor varsaymıyor, `ruling` ile GM hükmü bekliyor. Kural metniyle teyit edilmeli.

## Eksikler
Korkmuş/cezbedilmiş (kaynak ve görüş modeli yok), sağır, bitkinlik etkileri; durum süreleri; STR/DEX kurtarmaları; tepki, bonus eylem, fırsat saldırısı; yol engeli (hareket yalnızca mesafeyle); büyü, sınıf özellikleri, kalıcılık, gerçek oturum, ekranlar; oyuncunun kendi inisiyatif zarı. `verifyAuth` sunucuda gerçek oturuma bağlanmadıkça güvenlik sağlamaz. Durum nesnesi istemciden alınmamalı.

## Dosyalar
`combat-turn-engine.js`, `combat.test.js`, `INCELEME_VE_DURUM.md`, bu rapor. `combatant-engine.v1.js` değişmedi. Test: `node --test`.
