-- Filmi Flashback: record each visitor's time zone (e.g. America/Los_Angeles, Asia/Kolkata)
-- Paste all of this into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once. Only adds a column; nothing existing is changed or removed.
-- The time zone comes from the phone or computer's own clock setting, not from its IP address.

alter table public.events add column if not exists tz text;

create or replace function public.log_event(
  p_vid text, p_ev text, p_src text, p_first_src text, p_ref_host text,
  p_player text, p_era text, p_n int, p_score int, p_kind text, p_tz text
) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_ev not in ('visit', 'signup', 'tape_start', 'tape_end', 'share', 'wah')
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

-- The older version (without time zone) stays in place so phones with the old app still log normally.
