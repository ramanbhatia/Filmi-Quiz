-- Filmi Flashback: 4-digit PINs, so each name + city belongs to one person
-- Paste all of this into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once. Does not change any scores, titles, Wah! songs or Mehfils.
--
-- How it works
--   * Choosing or entering the right PIN gives that phone a secret key (the app keeps it).
--   * Once a player has a PIN, the database only accepts their scores, era progress,
--     Wah! changes and Mehfils from a phone that has their key.
--   * Players without a PIN yet keep working as before; the app asks them to choose one.
--   * 5 wrong PINs in a row locks that player for 15 minutes.
--   * PINs are stored scrambled (bcrypt); keys are stored as a one-way hash.
--   * Changes made here in the SQL Editor are never blocked.
--
-- Reset a forgotten PIN (the player then chooses a new one), e.g. for Priya in Seattle:
--   delete from player_tokens where name_key = 'priya' and city_key = 'seattle';
--   delete from player_pins   where name_key = 'priya' and city_key = 'seattle';

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.player_pins (
  name_key     text not null,
  city_key     text not null,
  pin_hash     text not null,
  fails        int  not null default 0,
  locked_until timestamptz,
  created_at   timestamptz not null default now(),
  primary key (name_key, city_key)
);

create table if not exists public.player_tokens (
  token_hash text primary key,
  name_key   text not null,
  city_key   text not null,
  created_at timestamptz not null default now()
);
create index if not exists player_tokens_player on public.player_tokens (name_key, city_key);

alter table public.player_pins   enable row level security;
alter table public.player_tokens enable row level security;
revoke all on public.player_pins, public.player_tokens from anon, authenticated;
-- No policies on purpose: the app can never read PINs or keys.


-- Does this name + city exist, and does it have a PIN?
create or replace function public.player_status(p_name text, p_city text)
returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'exists',  exists (select 1 from players     where name_key = lower(trim(p_name)) and city_key = lower(trim(p_city)))
            or exists (select 1 from player_pins where name_key = lower(trim(p_name)) and city_key = lower(trim(p_city))),
    'has_pin', exists (select 1 from player_pins where name_key = lower(trim(p_name)) and city_key = lower(trim(p_city))));
$$;


-- Choose a PIN (first time) or enter it (new phone). Returns a key for this phone.
create or replace function public.claim_player(p_name text, p_city text, p_pin text)
returns json
language plpgsql security definer set search_path = public, extensions as $$
declare
  k_n text := lower(trim(coalesce(p_name, '')));
  k_c text := lower(trim(coalesce(p_city, '')));
  r   player_pins%rowtype;
  v_new boolean := false;
  tok text;
begin
  if coalesce(p_pin, '') !~ '^[0-9]{4}$' then
    return json_build_object('ok', false, 'error', 'bad_pin');
  end if;
  if char_length(k_n) not between 1 and 30 or char_length(k_c) not between 1 and 40 then
    return json_build_object('ok', false, 'error', 'invalid_name');
  end if;

  select * into r from player_pins where name_key = k_n and city_key = k_c for update;
  if not found then
    insert into player_pins (name_key, city_key, pin_hash)
    values (k_n, k_c, crypt(p_pin, gen_salt('bf', 8)))
    on conflict (name_key, city_key) do nothing;
    if not found then   -- someone claimed it a moment ago
      return json_build_object('ok', false, 'error', 'wrong_pin', 'tries_left', 4);
    end if;
    v_new := true;
  else
    if r.locked_until is not null and r.locked_until > now() then
      return json_build_object('ok', false, 'error', 'locked',
                               'minutes', ceil(extract(epoch from (r.locked_until - now())) / 60));
    end if;
    if crypt(p_pin, r.pin_hash) <> r.pin_hash then
      if r.fails + 1 >= 5 then
        update player_pins set fails = 0, locked_until = now() + interval '15 minutes'
        where name_key = k_n and city_key = k_c;
        return json_build_object('ok', false, 'error', 'locked', 'minutes', 15);
      end if;
      update player_pins set fails = r.fails + 1, locked_until = null
      where name_key = k_n and city_key = k_c;
      return json_build_object('ok', false, 'error', 'wrong_pin', 'tries_left', 4 - r.fails);
    end if;
    update player_pins set fails = 0, locked_until = null where name_key = k_n and city_key = k_c;
  end if;

  tok := encode(gen_random_bytes(24), 'hex');
  insert into player_tokens (token_hash, name_key, city_key)
  values (encode(digest(tok, 'sha256'), 'hex'), k_n, k_c);
  return json_build_object('ok', true, 'token', tok, 'new_pin', v_new);
end $$;

revoke all on function public.player_status(text, text)       from public;
revoke all on function public.claim_player(text, text, text)  from public;
grant execute on function public.player_status(text, text)      to anon, authenticated;
grant execute on function public.claim_player(text, text, text) to anon, authenticated;


-- Guard: writes for a player who has a PIN need that player's key (sent by the app
-- in the x-player-token header). Requests from the SQL Editor have no headers and pass.
create or replace function public._require_player_key()
returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare
  j   jsonb := to_jsonb(case when tg_op = 'DELETE' then old else new end);
  nk  text  := coalesce(j ->> 'name_key', lower(trim(j ->> 'name')));
  ck  text  := coalesce(j ->> 'city_key', lower(trim(j ->> 'city')));
  hdr text  := nullif(current_setting('request.headers', true), '');
  tok text;
begin
  if hdr is null then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if exists (select 1 from player_pins where name_key = nk and city_key = ck) then
    tok := hdr::json ->> 'x-player-token';
    if tok is null or not exists (
         select 1 from player_tokens
         where token_hash = encode(digest(tok, 'sha256'), 'hex') and name_key = nk and city_key = ck) then
      raise exception 'pin required' using errcode = '42501';
    end if;
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;

drop trigger if exists require_player_key on public.players;
create trigger require_player_key before insert or update on public.players
  for each row execute function public._require_player_key();

drop trigger if exists require_player_key on public.player_decades;
create trigger require_player_key before insert or update on public.player_decades
  for each row execute function public._require_player_key();

drop trigger if exists require_player_key on public.player_great_songs;
create trigger require_player_key before insert or update or delete on public.player_great_songs
  for each row execute function public._require_player_key();

-- Mehfils: only new ones and new plays are checked (old Mehfils are tidied up automatically).
drop trigger if exists require_player_key on public.mehfils;
create trigger require_player_key before insert or update on public.mehfils
  for each row execute function public._require_player_key();

drop trigger if exists require_player_key on public.mehfil_plays;
create trigger require_player_key before insert or update on public.mehfil_plays
  for each row execute function public._require_player_key();
