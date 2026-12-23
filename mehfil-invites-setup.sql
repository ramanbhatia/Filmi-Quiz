-- Filmi Flashback: anyone who played a Mehfil can invite more friends to it,
-- and every play records who invited that player.
-- Paste all of this into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once. Does not change any scores, titles, Wah! songs or existing Mehfils.
--
-- invited_by holds the inviter's player key ("name|city", lower case):
--   the starter's key   = came from the starter's own link (a direct invite)
--   someone else's key  = a player forwarded the Mehfil to them
--   null                = played before this change (most likely the starter's link)

alter table public.mehfil_plays   add column if not exists invited_by text;
alter table public.mehfil_history add column if not exists invited_by text;

-- One short invite token per (Mehfil, inviter); it goes in the link as &i=TOKEN.
create table if not exists public.mehfil_invites (
  token       text primary key,
  code        text not null references public.mehfils (code) on delete cascade,
  inviter_key text not null,
  created_at  timestamptz not null default now(),
  unique (code, inviter_key)
);
alter table public.mehfil_invites enable row level security;
revoke all on public.mehfil_invites from anon, authenticated;

-- Keep the history copy (used by the "Mehfils together" leaderboard) in step, including invited_by
create or replace function public._copy_mehfil_play()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into mehfil_history (code, era, qids, name_key, city_key, results, played_at, invited_by)
  select new.code, m.era,
         array(select (q->>'id')::bigint from jsonb_array_elements(m.questions) with ordinality t(q, i) order by i),
         new.name_key, new.city_key, new.results, new.played_at, new.invited_by
  from mehfils m where m.code = new.code
  on conflict (code, name_key, city_key)
    do update set results = excluded.results, played_at = excluded.played_at, invited_by = excluded.invited_by;
  return new;
end $$;

-- A player who has played a Mehfil gets their invite token for it (the same one every time)
create or replace function public.mehfil_invite(p_code text, p_name text, p_city text)
returns text
language plpgsql security definer set search_path = public as $$
declare
  v_code text := upper(trim(p_code));
  v_key  text := lower(trim(p_name)) || '|' || lower(trim(p_city));
  v_tok  text;
begin
  if not exists (select 1 from mehfils where code = v_code and expires_at > now()) then
    raise exception 'mehfil not found';
  end if;
  if not exists (select 1 from mehfil_plays where code = v_code
                 and name_key = lower(trim(p_name)) and city_key = lower(trim(p_city))) then
    raise exception 'play it first';
  end if;
  select token into v_tok from mehfil_invites where code = v_code and inviter_key = v_key;
  if v_tok is not null then return v_tok; end if;
  perform _rate_check('mehfil_invite', v_key, 60, interval '1 hour');
  loop
    v_tok := array_to_string(array(
      select substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1)
      from generate_series(1, 6)), '');
    begin
      insert into mehfil_invites (token, code, inviter_key) values (v_tok, v_code, v_key);
      return v_tok;
    exception when unique_violation then
      select token into v_tok from mehfil_invites where code = v_code and inviter_key = v_key;
      if v_tok is not null then return v_tok; end if;   -- a second tap raced the first
    end;
  end loop;
end $$;

-- Record a play with who invited the player: the invite token's owner, or the starter if there's no valid token
create or replace function public.play_mehfil_by(p_code text, p_name text, p_city text, p_results text, p_invite text)
returns json
language plpgsql security definer set search_path = public as $$
declare
  v_code text := upper(trim(p_code));
  v_n    int;
  v_by   text;
begin
  if not _clean_label(p_name, 30) or not _clean_label(p_city, 40) then
    raise exception 'invalid name';
  end if;
  select n, name_key || '|' || city_key into v_n, v_by from mehfils where code = v_code and expires_at > now();
  if v_n is null then raise exception 'mehfil not found'; end if;
  if p_results is null or length(p_results) <> v_n or p_results !~ '^[CWSX]+$' then
    raise exception 'invalid mehfil';
  end if;
  perform _rate_check('mehfil_play', lower(trim(p_name)) || '|' || lower(trim(p_city)), 60, interval '1 hour');
  perform _rate_check('mehfil_play', 'all', 1000, interval '1 hour');

  select coalesce((select i.inviter_key from mehfil_invites i
                   where i.token = upper(trim(coalesce(p_invite, ''))) and i.code = v_code
                     and i.inviter_key <> lower(trim(p_name)) || '|' || lower(trim(p_city))), v_by)
    into v_by;

  insert into mehfil_plays (code, name, city, name_key, city_key, score, results, invited_by)
  values (v_code, trim(p_name), trim(p_city), lower(trim(p_name)), lower(trim(p_city)),
          length(p_results) - length(replace(p_results, 'C', '')), p_results, v_by)
  on conflict (code, name_key, city_key) do nothing;
  return get_mehfil(v_code);
end $$;

-- Older copies of the app still call play_mehfil: those plays are recorded as invited by the starter
create or replace function public.play_mehfil(p_code text, p_name text, p_city text, p_results text)
returns json
language sql security definer set search_path = public as $$
  select play_mehfil_by(p_code, p_name, p_city, p_results, null);
$$;

revoke all on function public.mehfil_invite(text, text, text) from public;
revoke all on function public.play_mehfil_by(text, text, text, text, text) from public;
revoke all on function public.play_mehfil(text, text, text, text) from public;
grant execute on function public.mehfil_invite(text, text, text) to anon, authenticated;
grant execute on function public.play_mehfil_by(text, text, text, text, text) to anon, authenticated;
grant execute on function public.play_mehfil(text, text, text, text) to anon, authenticated;
