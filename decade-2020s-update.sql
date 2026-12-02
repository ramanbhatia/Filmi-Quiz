-- Filmi Flashback: allow the 2020s ("20s", Reels Era) in per-decade progress and Mehfils.
-- Paste into Supabase > SQL Editor > New query, then Run. Safe to run more than once.
-- Needs decade-golden-update.sql and mehfil-setup.sql to have been run first.

-- 1) Per-decade progress (titles and era stats)
alter table public.player_decades drop constraint if exists player_decades_decade_check;
alter table public.player_decades add constraint player_decades_decade_check
  check (decade in ('50s','60s','70s','80s','90s','00s','10s','20s'));

create or replace function public.record_decades(p_name text, p_city text, p_decades json)
returns json
language plpgsql security definer set search_path = public as $$
declare
  v_name text := lower(trim(p_name));
  v_city text := lower(trim(p_city));
  v_key  text;
  v_val  json;
  v_p    int;
  v_c    int;
  v_tot  int := 0;
  v_out  json;
begin
  if not _clean_label(p_name, 30) or not _clean_label(p_city, 40) then
    raise exception 'invalid name';
  end if;
  if p_decades is null or json_typeof(p_decades) <> 'object' then
    raise exception 'invalid decades';
  end if;
  for v_key, v_val in select key, value from json_each(p_decades) loop
    if v_key not in ('50s','60s','70s','80s','90s','00s','10s','20s') then raise exception 'invalid decades'; end if;
    v_p := coalesce((v_val->>'played')::int, 0);
    v_c := coalesce((v_val->>'correct')::int, 0);
    if v_p < 0 or v_c < 0 or v_c > v_p then raise exception 'invalid decades'; end if;
    v_tot := v_tot + v_p;
  end loop;
  if v_tot < 1 or v_tot > 20 then raise exception 'invalid decades'; end if;

  perform _rate_check('decades', v_name || '|' || v_city, 30, interval '1 hour');
  perform _rate_check('decades', 'all', 500, interval '1 hour');

  for v_key, v_val in select key, value from json_each(p_decades) loop
    insert into player_decades (name_key, city_key, decade, played, correct)
    values (v_name, v_city, v_key, (v_val->>'played')::int, coalesce((v_val->>'correct')::int, 0))
    on conflict (name_key, city_key, decade) do update set
      played     = player_decades.played + excluded.played,
      correct    = player_decades.correct + excluded.correct,
      updated_at = now();
  end loop;

  select json_object_agg(decade, json_build_object('played', played, 'correct', correct)) into v_out
  from player_decades where name_key = v_name and city_key = v_city;
  return v_out;
end $$;

revoke all on function public.record_decades(text, text, json) from public;
grant execute on function public.record_decades(text, text, json) to anon, authenticated;

-- 2) Mehfils for the Reels Era
alter table public.mehfils drop constraint if exists mehfils_era_check;
alter table public.mehfils add constraint mehfils_era_check
  check (era in ('gold','80s','90s','00s','10s','20s','all'));

-- Start a Mehfil from the game just played. Returns the new code.
create or replace function public.create_mehfil(
  p_name text, p_city text, p_era text, p_mode text, p_len int, p_questions jsonb, p_results text)
returns text
language plpgsql security definer set search_path = public as $$
declare
  v_n    int;
  v_q    jsonb;
  v_code text;
  v_abc  text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  i      int;
begin
  if not _clean_label(p_name, 30) or not _clean_label(p_city, 40) then
    raise exception 'invalid name';
  end if;
  if p_questions is null or jsonb_typeof(p_questions) <> 'array' or length(p_questions::text) > 30000 then
    raise exception 'invalid mehfil';
  end if;
  v_n := jsonb_array_length(p_questions);
  if v_n < 1 or v_n > 20 or p_results is null or length(p_results) <> v_n or p_results !~ '^[CWS]+$'
     or p_era not in ('gold','80s','90s','00s','10s','20s','all') or p_mode not in ('mix','film','singer','actor')
     or p_len is null or p_len not between 3 and 30 then
    raise exception 'invalid mehfil';
  end if;
  for v_q in select * from jsonb_array_elements(p_questions) loop
    if jsonb_typeof(v_q) <> 'object'
       or jsonb_typeof(v_q->'id') <> 'number' or (v_q->>'id')::numeric <= 0
       or coalesce(v_q->>'kind', '') not in ('film','singer','actor')
       or coalesce(char_length(v_q->>'prompt'), 0) not between 1 and 120
       or jsonb_typeof(v_q->'options') <> 'array' or jsonb_array_length(v_q->'options') not between 2 and 4
       or exists (select 1 from jsonb_array_elements(v_q->'options') o
                  where jsonb_typeof(o) <> 'string' or char_length(o #>> '{}') not between 1 and 120)
       or not (v_q->'options') @> jsonb_build_array(v_q->>'answer')
       or jsonb_typeof(v_q->'offset') <> 'number' or (v_q->>'offset')::numeric not between 0 and 60 then
      raise exception 'invalid mehfil';
    end if;
  end loop;

  perform _rate_check('mehfil', lower(trim(p_name)) || '|' || lower(trim(p_city)), 20, interval '1 hour');
  perform _rate_check('mehfil', 'all', 300, interval '1 hour');

  delete from mehfils where expires_at < now() - interval '7 days';   -- tidy up old ones

  loop
    v_code := '';
    for i in 1..6 loop
      v_code := v_code || substr(v_abc, 1 + floor(random() * length(v_abc))::int, 1);
    end loop;
    exit when not exists (select 1 from mehfils where code = v_code);
  end loop;

  insert into mehfils (code, starter_name, starter_city, name_key, city_key, era, mode, clip_len, n, questions)
  values (v_code, trim(p_name), trim(p_city), lower(trim(p_name)), lower(trim(p_city)),
          p_era, p_mode, p_len, v_n, p_questions);
  insert into mehfil_plays (code, name, city, name_key, city_key, score, results)
  values (v_code, trim(p_name), trim(p_city), lower(trim(p_name)), lower(trim(p_city)),
          length(p_results) - length(replace(p_results, 'C', '')), p_results);
  return v_code;
end $$;
