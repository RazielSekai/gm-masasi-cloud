-- GM Masası S-01 Stage 2 — legacy snapshot güvenli geçişi
--
-- ZORUNLU ÖN KOŞUL:
-- 1) A16.35.0 S-01 istemci HTML'i canlı hostta yayımlanmış olmalı.
-- 2) Yayındaki dosyanın SHA-256 değeri onaylı manifest ile eşleşmeli.
-- 3) GM ve en az bir oyuncu oturumu yeni istemciyle açılmış olmalı.
-- 4) GM aktarımı ve oyuncu görünümü yeni RPC'lerle doğrulanmış olmalı.
--
-- Bu migration burada canlı sisteme uygulanmaz. Önce release gate tamamlanır.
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
