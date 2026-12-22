# S-01 — Bağımsız HTML Dağıtım Kontrolü

## Aday dosya

- Dosya: `GM_Masasi_A16_35_0_S01_GUVENLIK_GUNCELLEMESI.html`
- SHA-256: `6c318be6ad497241787b11e2e0576ae3a7cbb4169c261aa2299425835c832662`
- Durum: Aday istemci; canlı Supabase Stage 2 geçişi uygulanmış değildir.

## Dağıtımın kabul koşulları

- [ ] Şu anda tek kullanıcı varsa yalnızca kendi bilgisayarındaki bu dosyanın hash'ini doğrula. Birden fazla aktif katılımcı varsa herkes aynı dosyayı almalı.
- [ ] Aktif kullanıcıların eski açık oyun sekmelerini kapat.
- [ ] Aktif kullanıcılar yeni HTML dosyasını yeniden açsın.
- [ ] Her aktif kullanıcının yerel SHA-256 değeri onaylı değerle eşleşsin.
- [ ] Oyuncu snapshot çağrısı `dnd_get_player_snapshot_v1` olarak görüldü.
- [ ] GM hafızası çağrısı yalnızca GM istemcisinde `dnd_get_gm_memory_v1` olarak görüldü.
- [ ] GM aktarımı ve oyuncu görünümü smoke-test edildi.
- [ ] Tek kullanıcıysan ve ayrı oyuncu oturumu açılamıyorsa oyuncu akışı DOĞRULANAMADI olarak kaydedildi; ikinci bir kişi zorunlu tutulmadı.
- [ ] Aktif eski HTML oturumu kalmadı.

## Windows PowerShell hash doğrulaması

```powershell
Get-FileHash ".\GM_Masasi_A16_35_0_S01_GUVENLIK_GUNCELLEMESI.html" -Algorithm SHA256
```

Çıktıdaki Hash değeri yukarıdaki 64 karakterlik değerle aynı olmalıdır.

## Kural

Tek kullanıcılı durumda ikinci bir oyuncunun bulunması şart değildir. Ancak GM ve oyuncu arayüzü/oturum akışlarından hangileri gerçekten sınandıysa ayrı ayrı kaydedilmelidir. Kritik rol akışları doğrulanmadan `02_stage2_legacy_snapshot_cutover.sql` çalıştırılmaz. Web sitesi, hosting URL'si veya deployment varsayımı yoktur. Bu kontrol listesi katılımcıların cihazlarında yerel olarak tamamlanmalıdır.
