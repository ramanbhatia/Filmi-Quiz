-- Filmi Flashback: Today's tape (one daily tape per player, in the era they pick)
-- Paste all of this into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once. Only adds new tables and functions; nothing existing is changed.
--
-- How it works
--   * Each date + era has one stored tape of 5 songs. The first player to open it saves the set their
--     phone picked; everyone after them on that date gets exactly the same songs, clips and answers.
--   * "Date" is the player's own local date, so the songs change at their local midnight.
--   * Each player's first play of the day is kept (one daily tape per player per day).
--   * Friends' daily scores come from the Mehfil Circle (player_links), the same as the leaderboard.

-- ---------- tables (not readable directly; only through the functions below) ----------
create table if not exists public.daily_tapes (
  day        date        not null,
  era        text        not null,
  questions  jsonb       not null,
  created_at timestamptz not null default now(),
  primary key (day, era)
);
alter table public.daily_tapes enable row level security;
revoke all on public.daily_tapes from anon, authenticated;

create table if not exists public.daily_plays (
  day       date        not null,
  era       text        not null,
  name      text        not null,
  city      text        not null,
  name_key  text        not null,
  city_key  text        not null,
  score     int         not null,
  results   text        not null,
  played_at timestamptz not null default now(),
  primary key (day, name_key, city_key)
);
alter table public.daily_plays enable row level security;
revoke all on public.daily_plays from anon, authenticated;
create index if not exists daily_plays_player on public.daily_plays (name_key, city_key, day);

-- A player's local date can be a day either side of the server's date.
create or replace function public._daily_day_ok(p_day date)
returns boolean language sql stable as $$
  select p_day between (now() at time zone 'utc')::date - 2 and (now() at time zone 'utc')::date + 1;
$$;
revoke all on function public._daily_day_ok(date) from public, anon, authenticated;

-- ---------- today's tape for an era: returns the stored tape, saving p_questions if it's the first ----------
create or replace function public.get_daily(p_day date, p_era text, p_questions jsonb default null)
returns json
language plpgsql security definer set search_path = public as $$
declare
  v_q jsonb;
  v_n int;
begin
  if p_day is null or not _daily_day_ok(p_day)
     or p_era not in ('gold','80s','90s','00s','10s','20s') then
    raise exception 'invalid daily';
  end if;

  if not exists (select 1 from daily_tapes where day = p_day and era = p_era) then
    if p_questions is null then
      return null;                      -- nobody has opened it yet; the caller picks the songs and calls again
    end if;
    if jsonb_typeof(p_questions) <> 'array' or length(p_questions::text) > 20000 then
      raise exception 'invalid daily';
    end if;
    v_n := jsonb_array_length(p_questions);
    if v_n not between 3 and 5 then
      raise exception 'invalid daily';
    end if;
    for v_q in select * from jsonb_array_elements(p_questions) loop
      if jsonb_typeof(v_q) <> 'object'
         or jsonb_typeof(v_q->'id') <> 'number' or (v_q->>'id')::numeric <= 0
         or coalesce(v_q->>'kind', '') <> 'film'
         or coalesce(char_length(v_q->>'prompt'), 0) not between 1 and 120
         or jsonb_typeof(v_q->'options') <> 'array' or jsonb_array_length(v_q->'options') not between 2 and 4
         or exists (select 1 from jsonb_array_elements(v_q->'options') o
                    where jsonb_typeof(o) <> 'string' or char_length(o #>> '{}') not between 1 and 120)
         or not (v_q->'options') @> jsonb_build_array(v_q->>'answer')
         or jsonb_typeof(v_q->'offset') <> 'number' or (v_q->>'offset')::numeric not between 0 and 60 then
        raise exception 'invalid daily';
      end if;
    end loop;
    perform _rate_check('daily_create', 'all', 200, interval '1 hour');
    insert into daily_tapes (day, era, questions) values (p_day, p_era, p_questions)
    on conflict (day, era) do nothing;   -- if two phones race, the first one saved wins
  end if;

  return (select json_build_object('day', day, 'era', era, 'questions', questions)
          from daily_tapes where day = p_day and era = p_era);
end $$;
revoke all on function public.get_daily(date, text, jsonb) from public;
grant execute on function public.get_daily(date, text, jsonb) to anon, authenticated;

-- ---------- song ids used in an era's recent daily tapes (so new tapes avoid repeats) ----------
create or replace function public.daily_recent(p_era text, p_days int)
returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(distinct (q->>'id')::bigint), '[]'::json)
  from daily_tapes t, jsonb_array_elements(t.questions) q
  where t.era = p_era
    and t.day >= (now() at time zone 'utc')::date - least(greatest(coalesce(p_days, 0), 0), 400);
$$;
revoke all on function public.daily_recent(text, int) from public;
grant execute on function public.daily_recent(text, int) to anon, authenticated;

-- ---------- save a player's daily result (their first one for the day counts) ----------
create or replace function public.record_daily(p_day date, p_era text, p_name text, p_city text, p_results text)
returns json
language plpgsql security definer set search_path = public as $$
begin
  if not _clean_label(p_name, 30) or not _clean_label(p_city, 40) then
    raise exception 'invalid name';
  end if;
  if p_day is null or not _daily_day_ok(p_day)
     or p_era not in ('gold','80s','90s','00s','10s','20s')
     or p_results is null or p_results !~ '^[CWSX]{1,5}$' then
    raise exception 'invalid daily';
  end if;
  perform _rate_check('daily_play', lower(trim(p_name)) || '|' || lower(trim(p_city)), 30, interval '1 hour');

  insert into daily_plays (day, era, name, city, name_key, city_key, score, results)
  values (p_day, p_era, trim(p_name), trim(p_city), lower(trim(p_name)), lower(trim(p_city)),
          length(p_results) - length(replace(p_results, 'C', '')), p_results)
  on conflict (day, name_key, city_key) do nothing;

  return (select json_build_object('era', era, 'score', score, 'results', results)
          from daily_plays where day = p_day and name_key = lower(trim(p_name)) and city_key = lower(trim(p_city)));
end $$;
revoke all on function public.record_daily(date, text, text, text, text) from public;
grant execute on function public.record_daily(date, text, text, text, text) to anon, authenticated;

-- ---------- a player's own daily result for a date, plus their Mehfil Circle friends' results ----------
create or replace function public.daily_day(p_name text, p_city text, p_day date)
returns json
language sql stable security definer set search_path = public as $$
  with me as (select lower(trim(p_name)) as nk, lower(trim(p_city)) as ck)
  select json_build_object(
    'me', (select json_build_object('era', d.era, 'score', d.score, 'results', d.results)
           from daily_plays d, me where d.day = p_day and d.name_key = me.nk and d.city_key = me.ck),
    'friends', coalesce((
      select json_agg(json_build_object('name', d.name, 'era', d.era, 'score', d.score) order by d.score desc, d.played_at)
      from player_links l
      join me on l.name_key = me.nk and l.city_key = me.ck
      join daily_plays d on d.day = p_day and d.name_key = l.other_name_key and d.city_key = l.other_city_key), '[]'::json));
$$;
revoke all on function public.daily_day(text, text, date) from public;
grant execute on function public.daily_day(text, text, date) to anon, authenticated;
