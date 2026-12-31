-- Filmi Flashback: "Favorites Mehfil" (a Mehfil started from your Wah! Mixtape)
-- Paste into Supabase > SQL Editor > New query, then click Run. Safe to run more than once.
-- Adds a yes/no "fav" mark to each Mehfil and returns it to the app. Changes no scores or plays.

alter table public.mehfils add column if not exists fav boolean not null default false;

-- The person who started a Mehfil marks it as built from their Wah! Mixtape (within an hour of starting it)
create or replace function public.mark_mehfil_fav(p_code text, p_name text, p_city text)
returns void
language sql security definer set search_path = public as $$
  update mehfils set fav = true
  where code = upper(trim(p_code))
    and name_key = lower(trim(p_name)) and city_key = lower(trim(p_city))
    and created_at > now() - interval '1 hour';
$$;

create or replace function public.get_mehfil(p_code text)
returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'code', m.code, 'era', m.era, 'fav', m.fav, 'mode', m.mode, 'clip_len', m.clip_len, 'n', m.n,
    'questions', m.questions, 'starter_name', m.starter_name, 'starter_city', m.starter_city,
    'created_at', m.created_at, 'expires_at', m.expires_at,
    'plays', (select coalesce(json_agg(json_build_object('name', p.name, 'city', p.city, 'score', p.score,
                                                         'results', p.results, 'played_at', p.played_at)
                                       order by p.score desc, p.played_at asc), '[]'::json)
              from mehfil_plays p where p.code = m.code))
  from mehfils m
  where m.code = upper(trim(p_code)) and m.expires_at > now();
$$;

create or replace function public.my_mehfils(p_name text, p_city text)
returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(to_json(x) order by x.last_activity desc), '[]'::json)
  from (
    select m.code, m.era, m.fav, m.n, m.starter_name, m.starter_city, m.created_at, m.expires_at,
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

create or replace function public.get_mehfil_final(p_code text)
returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'code', m.code, 'era', m.era, 'fav', m.fav, 'mode', m.mode, 'clip_len', m.clip_len, 'n', m.n,
    'questions', m.questions, 'starter_name', m.starter_name, 'starter_city', m.starter_city,
    'created_at', m.created_at, 'expires_at', m.expires_at, 'ended', true,
    'plays', (select coalesce(json_agg(json_build_object('name', p.name, 'city', p.city, 'score', p.score,
                                                         'results', p.results, 'played_at', p.played_at)
                                       order by p.score desc, p.played_at asc), '[]'::json)
              from mehfil_plays p where p.code = m.code))
  from mehfils m
  where m.code = upper(trim(p_code)) and m.expires_at <= now();
$$;

create or replace function public.mehfil_ended(p_code text)
returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('era', m.era, 'fav', m.fav, 'starter_name', m.starter_name, 'n', m.n, 'expires_at', m.expires_at,
    'plays_count', (select count(*) from mehfil_plays p where p.code = m.code),
    'top3', (select coalesce(json_agg(json_build_object('name', t.name, 'city', t.city, 'score', t.score)
                                      order by t.score desc, t.played_at asc), '[]'::json)
             from (select p.name, p.city, p.score, p.played_at from mehfil_plays p where p.code = m.code
                   order by p.score desc, p.played_at asc limit 3) t))
  from mehfils m
  where m.code = upper(trim(p_code)) and m.expires_at <= now();
$$;

revoke all on function public.mark_mehfil_fav(text, text, text) from public;
revoke all on function public.get_mehfil(text)                   from public;
revoke all on function public.my_mehfils(text, text)             from public;
revoke all on function public.get_mehfil_final(text)             from public;
revoke all on function public.mehfil_ended(text)                 from public;
grant execute on function public.mark_mehfil_fav(text, text, text) to anon, authenticated;
grant execute on function public.get_mehfil(text)                   to anon, authenticated;
grant execute on function public.my_mehfils(text, text)             to anon, authenticated;
grant execute on function public.get_mehfil_final(text)             to anon, authenticated;
grant execute on function public.mehfil_ended(text)                 to anon, authenticated;
