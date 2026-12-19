-- Superstar Era: the 1970s become their own era (the Golden Era is now the 1950s–60s).
-- Lets Mehfils use the new era '70s'. Safe to run more than once.
alter table public.mehfils drop constraint if exists mehfils_era_check;
alter table public.mehfils add constraint mehfils_era_check
  check (era in ('gold','70s','80s','90s','00s','10s','20s','all'));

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
     or p_era not in ('gold','70s','80s','90s','00s','10s','20s','all') or p_mode not in ('mix','film','singer','actor')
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

revoke all on function public.create_mehfil(text, text, text, text, int, jsonb, text) from public;
grant execute on function public.create_mehfil(text, text, text, text, int, jsonb, text) to anon, authenticated;
