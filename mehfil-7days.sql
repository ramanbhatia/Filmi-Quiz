-- Filmi Flashback: Mehfils last 7 days instead of 30
-- Paste into Supabase > SQL Editor > New query, then click Run. Safe to run more than once.
-- New Mehfils will be open for 7 days. Mehfils that already exist keep their current end date.
-- Scores and Mehfil Circles are not affected (circles are kept in player_links).

alter table public.mehfils alter column expires_at set default now() + interval '7 days';

-- Optional: also shorten Mehfils that already exist, so every Mehfil ends 7 days after it started.
-- Any Mehfil older than 7 days would close straight away. Remove the two dashes below to run it.
-- update public.mehfils set expires_at = created_at + interval '7 days' where expires_at > created_at + interval '7 days';
