# GM Masası V5 — Ana Proje Üzerinden Canlı Test Ön Kontrolü

**Tarih:** 2026-12-26  
**Amaç:** Geliştirme aşamasındaki motorları dışarıda tutarak V5'in mevcut anlatı/oyuncu akışını ana GitHub deposu ve ana Supabase projesi üzerinden denemek.  
**Kullanıcı çalışma tercihi:** PowerShell, terminal, Docker, yerel Supabase veya kullanıcının kuracağı ayrı test ortamı kullanılmayacak. İşlemler mümkün olduğunca GitHub Actions ve Supabase uzaktan yönetim araçlarıyla yürütülecek.

## 1. Kaynak kod durumu

- Repo: `RazielSekai/gm-masasi-cloud`
- Donmuş ana dal: `main` @ `af221315ac5b46b9033eeb142b75cf189801c6f8`
- V5 geliştirme dalı: `feature/v5-narrative-bridge-20261226` @ `902a3f27ccc42f6c67befcd6acb2307d2b1e8524`
- GitHub compare: V5 dalı main'in **265 commit önünde, 0 commit gerisinde**.
- V5 mevcut CI: [Run #51939340857](https://github.com/RazielSekai/gm-masasi-cloud/actions/runs/51939340857) başarılı; 49/49 CI adımı, hikâye/Orchestrator test grubu 87/87.
- Bu test başarısı gerçek ana proje dağıtımı veya gerçek Gemini isteği olarak yorumlanmamalıdır.

## 2. Ana Supabase projesinin salt okunur ön kontrolü

Proje: `bfngnzjgozrlpaavlhjk`  
Durum: `ACTIVE_HEALTHY`; PostgreSQL 17.

Kontroller:
- Ana projede migration geçmişinde şu an 9 kayıt bulunuyor; V5 Runtime/NE V2/S-02 anlatı köprüsü migration'ları bu geçmişte yok.
- Edge Function listesi boş; `gm-v5-runtime`, `gm-v5-combat-owner`, `gm-orchestrator` ve `gm-context` dağıtılmış görünmüyor.
- `gm_combat.trusted_runtime_keys`, V5 operation tabloları, `s02_get_runtime_membership_v1`, `s02_get_runtime_room_context_v1`, V5 Runtime key registry ve operation RPC'leri mevcut değil.
- V4 tarafındaki `dnd_get_gm_memory_v1` ve `dnd_apply_gm_update_v4` RPC'leri mevcut.
- Ana veritabanında oda, oyuncu, sohbet, anlatı, envanter ve günlük kayıtları bulunmaktadır. Bu nedenle ana proje boş bir test veritabanı değildir.

## 3. İlk test kapsamı

Geliştirme aşamasındaki motorlar test kapsamına alınmayacaktır:
- Tam Savaş Motoru / Combat turn action entegrasyonu
- Spell Engine
- Henüz oluşturulmamış Lore Weaver, LoreMap, Loom ve Dünya Motoru
- Bekleyen Ölüm Kurtarmaları paketi

İlk kabul kapsamı:
1. A16.35.1 oyuncu arayüzü
2. S-02 kullanıcı üyeliği ve sohbet gönderimi
3. S-02 sohbet makbuzunun V5 Runtime'a aktarılması
4. Runtime → Orchestrator → GM Context → Gemini anlatı turu
5. NE V2 atomik anlatı makbuzu / tekrar deneme güvenliği
6. NPC Personality V1 ve Narrative Director V1 mevcut entegrasyonlarının gerçek dağıtım üstünde kabulü

## 4. Canlı test için eksikler

Ana projede şu anda kaynak koddan dağıtıma taşınması gereken V5 veritabanı ve Edge Function katmanı yoktur. Gerekli bileşenler V5 dalında mevcuttur; bunların ana projeye dağıtımı ayrı bir canlı değişikliktir.

Ayrıca uygulamanın A16.35.1 HTML dosyasını oyuncuların normal tarayıcıdan açabileceği bir statik sunum adresi yoktur. GitHub dosya görüntüleme sayfası HTML uygulamasını çalıştıran bir web sunumu değildir. Kullanıcıya PowerShell/terminal ile yerel sunucu başlatma adımı verilmeyecektir. Gerekirse aynı GitHub deposu üzerinden GitHub Pages gibi bir yayın yolu hazırlanmalıdır; bunun public erişim etkisi önceden açıklanmalıdır.

V5 Runtime ve Orchestrator için gereken sunucu sırları/bayrakları (ör. Runtime imzalama özel anahtarı, V5 ve narrative bridge feature flag'leri, Gemini API anahtarı, V4 yazma bayrağı) mevcut yönetim bağlantısından listelenememiştir. Bu değerlerin hazır olduğu varsayılmamalıdır. Hiçbir gizli değer kaynak koda, HTML'e veya GitHub'a yazılmamalıdır.

## 5. Güvenlik ve karar kapısı

- Bu belge oluşturulurken ana Supabase projesine **migration uygulanmadı**.
- Ana Supabase projesine **Edge Function deploy edilmedi**.
- Ana GitHub `main` dalı değiştirilmedi; V5 feature dalı merge edilmedi.
- Ana proje verileriyle test/seed satırı oluşturulmadı.
- Canlı migration, fonksiyon deploy'u, Auth ayarı veya veri yazımı öncesinde kullanıcıya hangi nesnelerin değişeceği ve V4/oyuncu akışına etkisi açıklanmalı; açık onay alınmalıdır.
- Kullanıcıdan PowerShell, CLI, Docker, yerel Supabase veya ayrı test projesi kurması istenmemelidir.

## 6. Sonuç

V5'in mevcut kodu aynı GitHub deposunda ve izole CI testleri başarılıdır; ancak ana Supabase projesi henüz V5 Runtime ve anlatı köprüsü dağıtımına hazır değildir. Ana proje üzerinden oynanabilir canlı testin önündeki engel kullanıcı tarafında terminal kurulumu değil; V5 migration/Edge Function dağıtımı, güvenli secret/flag yapılandırması ve oyuncuların açabileceği statik arayüz adresidir.

Bu kayıt bir deployment onayı değildir; güvenli canlı-test planı için doğrulanmış başlangıç durumudur.
