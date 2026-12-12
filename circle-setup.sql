-- Filmi Flashback: Mehfil Circle leaderboard
-- Paste all of this into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once. Does not change any scores, titles, Wah! songs or Mehfils.
--
-- Your Mehfil Circle = everyone who has played in the same Mehfil as you, whoever started it.
-- The app shows the leaderboard only when your circle has 2 or more other people.
--
-- Who-played-with-whom is kept in its own table, so circles don't shrink when old Mehfils
-- expire and are tidied away. It is filled in from the Mehfils that exist today, then kept
-- up to date automatically every time someone plays a Mehfil.

create table if not exists public.player_links (
  name_key       text not null,
  city_key       text not null,
  other_name_key text not null,
  other_city_key text not null,
  first_at       timestamptz not null default now(),
  primary key (name_key, city_key, other_name_key, other_city_key)
);

alter table public.player_links enable row level security;
revoke all on public.player_links from anon, authenticated;
-- No policies on purpose: the app reads circles only through my_circle() below.

-- Fill in from the Mehfils that still exist
insert into public.player_links (name_key, city_key, other_name_key, other_city_key, first_at)
select a.name_key, a.city_key, b.name_key, b.city_key, min(greatest(a.played_at, b.played_at))
from public.mehfil_plays a
join public.mehfil_plays b
  on a.code = b.code and (a.name_key, a.city_key) <> (b.name_key, b.city_key)
group by 1, 2, 3, 4
on conflict do nothing;

-- Keep it up to date: whenever someone plays a Mehfil, link them with everyone else in it
create or replace function public._link_mehfil_players()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into player_links (name_key, city_key, other_name_key, other_city_key)
  select new.name_key, new.city_key, p.name_key, p.city_key
  from mehfil_plays p
  where p.code = new.code and (p.name_key, p.city_key) <> (new.name_key, new.city_key)
  union all
  select p.name_key, p.city_key, new.name_key, new.city_key
  from mehfil_plays p
  where p.code = new.code and (p.name_key, p.city_key) <> (new.name_key, new.city_key)
  on conflict do nothing;
  return new;
end $$;

drop trigger if exists link_mehfil_players on public.mehfil_plays;
create trigger link_mehfil_players after insert on public.mehfil_plays
  for each row execute function public._link_mehfil_players();

-- A player's circle: how many others, plus leaderboard rows for everyone in it (including them)
create or replace function public.my_circle(p_name text, p_city text)
returns json
language sql stable security definer set search_path = public as $$
  with me as (select lower(trim(p_name)) as nk, lower(trim(p_city)) as ck),
  others as (
    select l.other_name_key as nk, l.other_city_key as ck
    from player_links l, me
    where l.name_key = me.nk and l.city_key = me.ck
  ),
  mem as (select nk, ck from others union select nk, ck from me)
  select json_build_object(
    'others', (select count(*) from others),
    'players', coalesce((
      select json_agg(json_build_object(
        'name', p.name, 'city', p.city, 'name_key', p.name_key, 'city_key', p.city_key,
        'songs_played', p.songs_played, 'songs_correct', p.songs_correct, 'best_streak', p.best_streak))
      from players p join mem on p.name_key = mem.nk and p.city_key = mem.ck
      where p.songs_played > 0), '[]'::json),
    'decades', coalesce((
      select json_agg(json_build_object(
        'name_key', d.name_key, 'city_key', d.city_key, 'decade', d.decade,
        'played', d.played, 'correct', d.correct))
      from player_decades d join mem on d.name_key = mem.nk and d.city_key = mem.ck
      where d.played > 0), '[]'::json));
$$;

revoke all on function public.my_circle(text, text) from public;
grant execute on function public.my_circle(text, text) to anon, authenticated;
