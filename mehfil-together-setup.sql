-- Filmi Flashback: leaderboard "Mehfils together" view
-- Paste all of this into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once. Does not change any scores, titles, Wah! songs or Mehfils.
--
-- Mehfils are tidied away a week after they end, and their plays go with them. So that the
-- "Mehfils together" leaderboard keeps counting old Mehfils, each play is also copied into a
-- small history table (which songs were asked, and how that player did on each).

create table if not exists public.mehfil_history (
  code      text not null,
  era       text not null,
  qids      bigint[] not null,       -- song ids in play order
  name_key  text not null,
  city_key  text not null,
  results   text not null,           -- one letter per song: C correct, W wrong, S skipped, X couldn't load
  played_at timestamptz not null,
  primary key (code, name_key, city_key)
);
create index if not exists mehfil_history_player on public.mehfil_history (name_key, city_key);
alter table public.mehfil_plays   add column if not exists invited_by text;   -- see mehfil-invites-setup.sql
alter table public.mehfil_history add column if not exists invited_by text;

alter table public.mehfil_history enable row level security;
revoke all on public.mehfil_history from anon, authenticated;
-- No policies on purpose: the app reads it only through my_circle_together() below.

-- Copy in every play from the Mehfils that still exist
insert into public.mehfil_history (code, era, qids, name_key, city_key, results, played_at)
select p.code, m.era,
       array(select (q->>'id')::bigint from jsonb_array_elements(m.questions) with ordinality t(q, i) order by i),
       p.name_key, p.city_key, p.results, p.played_at
from public.mehfil_plays p join public.mehfils m on m.code = p.code
on conflict (code, name_key, city_key) do nothing;

-- Keep it up to date: every new play is copied in too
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

drop trigger if exists copy_mehfil_play on public.mehfil_plays;
create trigger copy_mehfil_play after insert or update on public.mehfil_plays
  for each row execute function public._copy_mehfil_play();

-- Every Mehfil you played that at least one other person also played, with everyone's results
create or replace function public.my_circle_together(p_name text, p_city text)
returns json
language sql stable security definer set search_path = public as $$
  with me as (select lower(trim(p_name)) as nk, lower(trim(p_city)) as ck),
  mine as (
    select h.code from mehfil_history h, me
    where h.name_key = me.nk and h.city_key = me.ck
  ),
  shared as (
    select h.code from mehfil_history h join mine using (code)
    group by h.code having count(*) >= 2
  )
  select coalesce(json_agg(json_build_object(
           'code', s.code,
           'q', (select h.qids from mehfil_history h where h.code = s.code limit 1),
           'plays', (select json_agg(json_build_object(
                        'k', h.name_key || '|' || h.city_key, 'r', h.results, 'at', h.played_at)
                      order by h.played_at)
                     from mehfil_history h where h.code = s.code))), '[]'::json)
  from shared s;
$$;

revoke all on function public.my_circle_together(text, text) from public;
grant execute on function public.my_circle_together(text, text) to anon, authenticated;
