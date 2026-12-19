-- Today's tape: include each friend's song-by-song results (for the notes in "Your Mehfil Circle · today").
-- Same function as in daily-setup.sql, with 'results' added to each friend. Safe to run more than once.
create or replace function public.daily_day(p_name text, p_city text, p_day date)
returns json
language sql stable security definer set search_path = public as $$
  with me as (select lower(trim(p_name)) as nk, lower(trim(p_city)) as ck)
  select json_build_object(
    'me', (select json_build_object('era', d.era, 'score', d.score, 'results', d.results)
           from daily_plays d, me where d.day = p_day and d.name_key = me.nk and d.city_key = me.ck),
    'friends', coalesce((
      select json_agg(json_build_object('name', d.name, 'era', d.era, 'score', d.score, 'results', d.results) order by d.score desc, d.played_at)
      from player_links l
      join me on l.name_key = me.nk and l.city_key = me.ck
      join daily_plays d on d.day = p_day and d.name_key = l.other_name_key and d.city_key = l.other_city_key), '[]'::json));
$$;
revoke all on function public.daily_day(text, text, date) from public;
grant execute on function public.daily_day(text, text, date) to anon, authenticated;
