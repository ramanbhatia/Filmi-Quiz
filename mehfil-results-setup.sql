-- Filmi Flashback: Mehfil results (who won, final standings, Mehfil wins) and 7-day Mehfils
-- Paste all of this into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once. Does not change any scores, titles, Wah! songs or plays.
--
-- What it does:
--  1. New Mehfils stay open for 7 days. Mehfils already running keep their end date.
--  2. Keeps a small record of when each Mehfil ends, so wins can still be counted after
--     the Mehfil itself is tidied away (a week after it ends).
--  3. my_mehfils() also returns Mehfils that ended in the last 7 days, with the top 3 and your place.
--  4. New: get_mehfil_final(), my_mehfil_stats(), mehfil_wins(). mehfil_ended() now includes the top 3.

-- 1. New Mehfils last 7 days
alter table public.mehfils alter column expires_at set default now() + interval '7 days';

-- 2. When each Mehfil ends (kept after the Mehfil is deleted)
create table if not exists public.mehfil_ends (
  code       text primary key,
  era        text not null,
  n          int  not null,
  name_key   text not null,   -- who started it
  city_key   text not null,
  expires_at timestamptz not null
);
alter table public.mehfil_ends enable row level security;
revoke all on public.mehfil_ends from anon, authenticated;

insert into public.mehfil_ends (code, era, n, name_key, city_key, expires_at)
select code, era, n, name_key, city_key, expires_at from public.mehfils
on conflict (code) do update set expires_at = excluded.expires_at;

-- Mehfils already tidied away: their plays are still in mehfil_history. They ended long ago;
-- the first person to play a Mehfil is the one who started it.
insert into public.mehfil_ends (code, era, n, name_key, city_key, expires_at)
select distinct on (h.code) h.code, h.era, length(h.results), h.name_key, h.city_key,
       (select max(x.played_at) from public.mehfil_history x where x.code = h.code)
from public.mehfil_history h
where not exists (select 1 from public.mehfils m where m.code = h.code)
order by h.code, h.played_at
on conflict (code) do nothing;

create or replace function public._note_mehfil_end()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into mehfil_ends (code, era, n, name_key, city_key, expires_at)
  values (new.code, new.era, new.n, new.name_key, new.city_key, new.expires_at)
  on conflict (code) do update set expires_at = excluded.expires_at;
  return new;
end $$;

drop trigger if exists note_mehfil_end on public.mehfils;
create trigger note_mehfil_end after insert or update of expires_at on public.mehfils
  for each row execute function public._note_mehfil_end();

-- Everyone who won an ended Mehfil: the top score (ties all win), at least 2 players, score above 0
create or replace view public.mehfil_winners with (security_invoker = true) as
  with sc as (
    select h.code, h.name_key, h.city_key,
           length(h.results) - length(replace(h.results, 'C', '')) as score
    from mehfil_history h join mehfil_ends e on e.code = h.code
    where e.expires_at <= now()),
  g as (select code, max(score) as mx from sc group by code having count(*) >= 2)
  select sc.code, sc.name_key, sc.city_key
  from sc join g on g.code = sc.code
  where sc.score = g.mx and g.mx > 0;
revoke all on public.mehfil_winners from anon, authenticated;

-- 3. Your Mehfils: open ones, plus ones that ended in the last 7 days (with the top 3 and your place)
create or replace function public.my_mehfils(p_name text, p_city text)
returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(to_json(x) order by x.last_activity desc), '[]'::json)
  from (
    select m.code, m.era, m.n, m.starter_name, m.starter_city, m.created_at, m.expires_at,
           (m.name_key = lower(trim(p_name)) and m.city_key = lower(trim(p_city))) as mine,
           (select count(*) from mehfil_plays p where p.code = m.code) as plays_count,
           (select json_build_object('name', p.name, 'city', p.city, 'score', p.score)
              from mehfil_plays p where p.code = m.code order by p.score desc, p.played_at asc limit 1) as top,
           (select count(*) from mehfil_plays p where p.code = m.code
              and p.score = (select max(q.score) from mehfil_plays q where q.code = m.code)) as top_count,
           (select coalesce(json_agg(json_build_object('name', t.name, 'city', t.city, 'score', t.score)
                                     order by t.score desc, t.played_at asc), '[]'::json)
              from (select p.name, p.city, p.score, p.played_at from mehfil_plays p where p.code = m.code
                    order by p.score desc, p.played_at asc limit 3) t) as top3,
           mp.score as my_score,
           (select 1 + count(*) from mehfil_plays p where p.code = m.code and p.score > mp.score) as my_rank,
           (select max(p.played_at) from mehfil_plays p where p.code = m.code) as last_activity
    from mehfils m
    join mehfil_plays mp on mp.code = m.code
      and mp.name_key = lower(trim(p_name)) and mp.city_key = lower(trim(p_city))
    where m.expires_at > now() - interval '7 days'
    order by last_activity desc
    limit 50
  ) x;
$$;

-- 4a. An ended Mehfil with its questions and everyone's results (for "See results")
create or replace function public.get_mehfil_final(p_code text)
returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'code', m.code, 'era', m.era, 'mode', m.mode, 'clip_len', m.clip_len, 'n', m.n,
    'questions', m.questions, 'starter_name', m.starter_name, 'starter_city', m.starter_city,
    'created_at', m.created_at, 'expires_at', m.expires_at, 'ended', true,
    'plays', (select coalesce(json_agg(json_build_object('name', p.name, 'city', p.city, 'score', p.score,
                                                         'results', p.results, 'played_at', p.played_at)
                                       order by p.score desc, p.played_at asc), '[]'::json)
              from mehfil_plays p where p.code = m.code))
  from mehfils m
  where m.code = upper(trim(p_code)) and m.expires_at <= now();
$$;

-- 4b. Your Mehfil record: wins, Mehfils played, Mehfils started
create or replace function public.my_mehfil_stats(p_name text, p_city text)
returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'wins',    (select count(*) from mehfil_winners w
                where w.name_key = lower(trim(p_name)) and w.city_key = lower(trim(p_city))),
    'played',  (select count(*) from mehfil_history h
                where h.name_key = lower(trim(p_name)) and h.city_key = lower(trim(p_city))),
    'started', (select count(*) from mehfil_ends e
                where e.name_key = lower(trim(p_name)) and e.city_key = lower(trim(p_city))));
$$;

-- 4c. Mehfil wins for the players shown on a leaderboard ("name|city" keys, lowercase)
create or replace function public.mehfil_wins(p_keys text[])
returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_object_agg(k, c), '{}'::json)
  from (select w.name_key || '|' || w.city_key as k, count(*) as c
        from mehfil_winners w
        where w.name_key || '|' || w.city_key = any (p_keys[1:300])
        group by 1) x;
$$;

-- 4d. Old Mehfil links: also say who won (names, cities and scores of the top 3 only)
create or replace function public.mehfil_ended(p_code text)
returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('era', m.era, 'starter_name', m.starter_name, 'n', m.n, 'expires_at', m.expires_at,
    'plays_count', (select count(*) from mehfil_plays p where p.code = m.code),
    'top3', (select coalesce(json_agg(json_build_object('name', t.name, 'city', t.city, 'score', t.score)
                                      order by t.score desc, t.played_at asc), '[]'::json)
             from (select p.name, p.city, p.score, p.played_at from mehfil_plays p where p.code = m.code
                   order by p.score desc, p.played_at asc limit 3) t))
  from mehfils m
  where m.code = upper(trim(p_code)) and m.expires_at <= now();
$$;

revoke all on function public.my_mehfils(text, text)       from public;
revoke all on function public.get_mehfil_final(text)       from public;
revoke all on function public.my_mehfil_stats(text, text)  from public;
revoke all on function public.mehfil_wins(text[])          from public;
revoke all on function public.mehfil_ended(text)           from public;
grant execute on function public.my_mehfils(text, text)      to anon, authenticated;
grant execute on function public.get_mehfil_final(text)      to anon, authenticated;
grant execute on function public.my_mehfil_stats(text, text) to anon, authenticated;
grant execute on function public.mehfil_wins(text[])         to anon, authenticated;
grant execute on function public.mehfil_ended(text)          to anon, authenticated;

-- 5. Usage tracking: also keep "mehfil_result" (results card closed or shared) and "wah_nudge" events
create or replace function public.log_event(
  p_vid text, p_ev text, p_src text, p_first_src text, p_ref_host text,
  p_player text, p_era text, p_n int, p_score int, p_kind text, p_tz text
) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_ev not in ('visit', 'signup', 'tape_start', 'tape_end', 'share', 'wah', 'wah_nudge', 'mehfil_result')
     or char_length(coalesce(p_vid, '')) not between 6 and 40 then
    return;
  end if;
  insert into events (vid, ev, src, first_src, ref_host, player, era, n, score, kind, tz)
  values (p_vid, p_ev, left(p_src, 24), left(p_first_src, 24), left(p_ref_host, 60), left(p_player, 80),
          left(p_era, 8), least(greatest(p_n, 0), 100), least(greatest(p_score, 0), 100), left(p_kind, 16),
          case when p_tz ~ '^[A-Za-z_]+(/[A-Za-z0-9_+-]+){0,2}$' then left(p_tz, 40) end);
end $$;
revoke all on function public.log_event(text, text, text, text, text, text, text, int, int, text, text) from public;
grant execute on function public.log_event(text, text, text, text, text, text, text, int, int, text, text) to anon, authenticated;
