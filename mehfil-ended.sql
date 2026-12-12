-- Filmi Flashback: friendlier page for Mehfil links that have ended
-- Paste into Supabase > SQL Editor > New query, then click Run. Safe to run more than once.
-- Lets the app tell someone with an old link which era the Mehfil was, so it can offer
-- them a tape from that era. Only for Mehfils that have ended; returns no scores or songs.

create or replace function public.mehfil_ended(p_code text)
returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('era', m.era, 'starter_name', m.starter_name, 'n', m.n, 'expires_at', m.expires_at)
  from mehfils m
  where m.code = upper(trim(p_code)) and m.expires_at <= now();
$$;

revoke all on function public.mehfil_ended(text) from public;
grant execute on function public.mehfil_ended(text) to anon, authenticated;
