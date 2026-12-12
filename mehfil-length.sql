-- Filmi Flashback: Mehfils last 10 days
-- Paste into Supabase > SQL Editor > New query, then click Run. Safe to run more than once.
-- New Mehfils will be open for 10 days, and every existing Mehfil will end 10 days after it started.
-- Scores and Mehfil Circles are not affected (circles are kept in player_links).

alter table public.mehfils alter column expires_at set default now() + interval '10 days';

update public.mehfils set expires_at = created_at + interval '10 days';
