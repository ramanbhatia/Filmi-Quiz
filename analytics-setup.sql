-- Filmi Flashback: usage tracking (where players come from, and what they do)
-- Paste all of this into Supabase > SQL Editor > New query, then click Run.
-- Safe to run more than once. Does not touch players, scores or Wah! saves.
-- Events are private: the app can write them but cannot read them back.
-- No cookies: each browser gets a random visitor id kept in its own storage.

create table if not exists public.events (
  id         bigint generated always as identity primary key,
  at         timestamptz not null default now(),
  vid        text not null,   -- random id for one browser
  ev         text not null,   -- visit, signup, tape_start, tape_end, share, wah
  src        text,            -- where this visit came from: flyer, title, mixtape, mehfil, ref, direct
  first_src  text,            -- where this browser first came from (never changes)
  ref_host   text,            -- referring website, e.g. facebook.com
  player     text,            -- name|city of the signed-in player, if any
  era        text,
  n          int,             -- songs played (tape_end)
  score      int,             -- songs right (tape_end)
  kind       text             -- extra detail: share type, mehfil or not, new or returning visit
);
create index if not exists events_at  on public.events (at);
create index if not exists events_vid on public.events (vid);

alter table public.events enable row level security;
-- No select policy on purpose: the app can't read events back.

create or replace function public.log_event(
  p_vid text, p_ev text, p_src text, p_first_src text, p_ref_host text,
  p_player text, p_era text, p_n int, p_score int, p_kind text
) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_ev not in ('visit', 'signup', 'tape_start', 'tape_end', 'share', 'wah')
     or char_length(coalesce(p_vid, '')) not between 6 and 40 then
    return;
  end if;
  insert into events (vid, ev, src, first_src, ref_host, player, era, n, score, kind)
  values (p_vid, p_ev, left(p_src, 24), left(p_first_src, 24), left(p_ref_host, 60), left(p_player, 80),
          left(p_era, 8), least(greatest(p_n, 0), 100), least(greatest(p_score, 0), 100), left(p_kind, 16));
end $$;

revoke all on function public.log_event(text, text, text, text, text, text, text, int, int, text) from public;
grant execute on function public.log_event(text, text, text, text, text, text, text, int, int, text) to anon, authenticated;
