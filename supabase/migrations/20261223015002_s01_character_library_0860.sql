-- GM Masası 08.6.0 — Kişisel Karakter Kütüphanesi
-- Local ordering repair: install before S-02 approval/visibility migrations.
-- Original behavior preserved; grants tightened to the S-02 authenticated model.
BEGIN;

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.dnd_character_libraries (
  owner_key_hash text primary key
    check (owner_key_hash ~ '^[a-f0-9]{64}$'),
  characters jsonb not null default '[]'::jsonb
    check (jsonb_typeof(characters) = 'array' and jsonb_array_length(characters) <= 3),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.dnd_character_libraries enable row level security;
revoke all on table public.dnd_character_libraries from public, anon, authenticated;
alter table public.dnd_character_libraries owner to postgres;

create or replace function public.dnd_get_character_library(p_library_key text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_hash text;
  v_characters jsonb;
begin
  if p_library_key is null or p_library_key !~ '^[a-fA-F0-9]{64}$' then
    raise exception 'Karakter kütüphanesi anahtarı geçersiz.';
  end if;

  v_hash := encode(digest(convert_to(lower(p_library_key), 'UTF8'), 'sha256'), 'hex');
  select characters into v_characters
  from public.dnd_character_libraries
  where owner_key_hash = v_hash;

  return coalesce(v_characters, '[]'::jsonb);
end;
$$;

create or replace function public.dnd_save_character_library(
  p_library_key text,
  p_characters jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_hash text;
  v_item jsonb;
begin
  if p_library_key is null or p_library_key !~ '^[a-fA-F0-9]{64}$' then
    raise exception 'Karakter kütüphanesi anahtarı geçersiz.';
  end if;

  if p_characters is null or jsonb_typeof(p_characters) <> 'array' then
    raise exception 'Karakter listesi geçersiz.';
  end if;
  if jsonb_array_length(p_characters) > 3 then
    raise exception 'Bir oyuncu en fazla 3 karakter saklayabilir.';
  end if;
  if pg_column_size(p_characters) > 2200000 then
    raise exception 'Karakter kütüphanesi boyut sınırını aşıyor.';
  end if;

  for v_item in select value from jsonb_array_elements(p_characters)
  loop
    if jsonb_typeof(v_item) <> 'object'
       or jsonb_typeof(v_item->'character') <> 'object'
       or length(trim(coalesce(v_item #>> '{character,name}', ''))) = 0 then
      raise exception 'Kütüphanede adı olmayan veya geçersiz bir karakter var.';
    end if;
  end loop;

  v_hash := encode(digest(convert_to(lower(p_library_key), 'UTF8'), 'sha256'), 'hex');

  insert into public.dnd_character_libraries(owner_key_hash, characters, updated_at)
  values (v_hash, p_characters, now())
  on conflict (owner_key_hash)
  do update set characters = excluded.characters, updated_at = now();

  return p_characters;
end;
$$;

alter function public.dnd_get_character_library(text) owner to postgres;
alter function public.dnd_save_character_library(text, jsonb) owner to postgres;

revoke all on function public.dnd_get_character_library(text) from public, anon, authenticated;
revoke all on function public.dnd_save_character_library(text, jsonb) from public, anon, authenticated;
grant execute on function public.dnd_get_character_library(text) to authenticated;
grant execute on function public.dnd_save_character_library(text, jsonb) to authenticated;

comment on table public.dnd_character_libraries is
  'GM Masası 08.6.0: oda ve oyuncu kayıtlarından bağımsız, oyuncu anahtarıyla erişilen en fazla üç karakterlik kütüphane.';

COMMIT;