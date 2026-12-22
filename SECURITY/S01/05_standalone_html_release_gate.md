# S-01 — Bağımsız HTML Dağıtım Kontrolü

## Aday dosya

- Dosya: `GM_Masasi_A16_35_0_S01_GUVENLIK_GUNCELLEMESI.html`
- SHA-256: `6c318be6ad497241787b11e2e0576ae3a7cbb4169c261aa2299425835c832662`
- Durum: Aday istemci; canlı Supabase Stage 2 geçişi uygulanmış değildir.

## Dağıtımın kabul koşulları

- [ ] GM bu tam dosyayı aldı.
- [ ] Her oyuncu bu tam dosyayı aldı.
- [ ] Her katılımcı eski açık oyun sekmelerini kapattı.
- [ ] Her katılımcı yeni HTML dosyasını yeniden açtı.
- [ ] Her katılımcı yerel SHA-256 değerini doğruladı ve onaylı değerle eşleşti.
- [ ] Oyuncu snapshot çağrısı `dnd_get_player_snapshot_v1` olarak görüldü.
- [ ] GM hafızası çağrısı yalnızca GM istemcisinde `dnd_get_gm_memory_v1` olarak görüldü.
- [ ] GM aktarımı ve oyuncu görünümü smoke-test edildi.
- [ ] Eski HTML kullanan veya teyit vermemiş katılımcı kalmadı.

## Windows PowerShell hash doğrulaması

```powershell
Get-FileHash ".\\GM_Masasi_A16_35_0_S01_GUVENLIK_GUNCELLEMESI.html" -Algorithm SHA256
```

Çıktıdaki Hash değeri yukarıdaki 64 karakterlik değerle aynı olmalıdır.

## Kural

Tüm kutular doğrulanmadan `02_stage2_legacy_snapshot_cutover.sql` çalıştırılmaz. Web sitesi, hosting URL'si veya deployment varsayımı yoktur. Bu kontrol listesi katılımcıların cihazlarında yerel olarak tamamlanmalıdır.
