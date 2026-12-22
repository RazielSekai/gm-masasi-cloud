-- GM Masası S-01 Stage 2 — legacy snapshot güvenli geçişi
--
-- ZORUNLU ÖN KOŞUL (bağımsız HTML istemcisi):
-- 1) GM ve bütün oyuncular aşağıdaki SHA-256 değerine sahip aynı HTML dosyasını kullanmalı:
--    6c318be6ad497241787b11e2e0576ae3a7cbb4169c261aa2299425835c832662
-- 2) Her katılımcı eski sekmeleri kapatıp bu dosyayla yeniden açmış olmalı.
-- 3) GM ve oyuncu oturumu yeni snapshot uçlarıyla çalışmış olmalı.
-- 4) GM aktarımı ve oyuncu görünümü gerçek oturumda doğrulanmış olmalı.
--
-- Bu proje için yayımlanmış site/hosting URL'si yoktur; URL veya deploy kanıtı aranmaz.
-- Bu migration burada canlı sisteme uygulanmaz. Önce bağımsız HTML release gate tamamlanır.
-- Eski dnd_get_snapshot imzası korunur; artık yalnızca güvenli public projection döner.
-- SECURITY INVOKER seçilmiştir: sarmalayıcı ayrıcalık yükseltmez. Asıl tablo
-- erişimi ve invite-key doğrulaması dnd_get_player_snapshot_v1 içinde kalır.

CREATE OR REPLACE FUNCTION public.dnd_get_snapshot(
  p_room_code text,
  p_invite_key text
)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path TO 'pg_catalog'
AS $function$
  SELECT public.dnd_get_player_snapshot_v1(p_room_code, p_invite_key);
$function$;

REVOKE ALL ON FUNCTION public.dnd_get_snapshot(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dnd_get_snapshot(text, text) TO anon, authenticated;
