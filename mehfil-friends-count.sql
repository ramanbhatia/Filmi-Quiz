-- Filmi Flashback: "Played with N friends" on the Mehfil wins panel
-- Paste into Supabase > SQL Editor > New query, then click Run. Safe to run more than once.
-- Adds a count of the different people you've played Mehfils with. Changes no data.

create or replace function public.my_mehfil_stats(p_name text, p_city text)
returns json
language sql stable security definer set search_path = public as $$
  with me as (select lower(trim(p_name)) as nk, lower(trim(p_city)) as ck)
  select json_build_object(
    'wins',    (select count(*) from mehfil_winners w, me where w.name_key = me.nk and w.city_key = me.ck),
    'played',  (select count(*) from mehfil_history h, me where h.name_key = me.nk and h.city_key = me.ck),
    'started', (select count(*) from mehfil_ends e, me where e.name_key = me.nk and e.city_key = me.ck),
    'friends', (select count(distinct (o.name_key, o.city_key))
                from mehfil_history h join mehfil_history o on o.code = h.code, me
                where h.name_key = me.nk and h.city_key = me.ck
                  and not (o.name_key = me.nk and o.city_key = me.ck)));
$$;

revoke all on function public.my_mehfil_stats(text, text) from public;
grant execute on function public.my_mehfil_stats(text, text) to anon, authenticated;
