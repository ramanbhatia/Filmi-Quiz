-- Filmi Flashback: growth reports
-- Run any one query at a time in Supabase > SQL Editor.
-- Sources: flyer (QR code), title (title-card share), mixtape (Wah! Mixtape share),
-- mehfil (Mehfil invite link), ref (another website), direct (typed or bookmarked).


-- 1. Visitors per day, by where they came from (last 30 days)
select date_trunc('day', at at time zone 'America/Los_Angeles')::date as day,
       src,
       count(distinct vid)                                   as visitors,
       count(distinct vid) filter (where kind = 'new')       as new_visitors
from events
where ev = 'visit' and at > now() - interval '30 days'
group by 1, 2
order by 1 desc, 3 desc;


-- 2. Funnel by first source: did new visitors sign up, play, and come back?
with v as (
  select vid,
         min(first_src)                                                     as first_src,
         bool_or(ev = 'signup')                                             as signed_up,
         bool_or(ev = 'tape_end')                                           as finished_tape,
         count(distinct (at at time zone 'America/Los_Angeles')::date) > 1  as came_back
  from events
  group by vid
)
select first_src,
       count(*)                                             as visitors,
       count(*) filter (where signed_up)                    as signed_up,
       count(*) filter (where finished_tape)                as finished_a_tape,
       count(*) filter (where came_back)                    as came_back_another_day,
       round(100.0 * count(*) filter (where signed_up) / nullif(count(*), 0)) as signup_pct
from v
group by first_src
order by visitors desc;


-- 3. Growth from sharing: shares sent, and the new visitors and players they brought
select s.kind                                                            as share_type,
       s.shares,
       coalesce(n.new_visitors, 0)                                       as new_visitors_from_it,
       coalesce(n.new_players, 0)                                        as new_players_from_it
from (select kind, count(*) as shares from events where ev = 'share' group by kind) s
left join (
  select first_src,
         count(distinct vid)                                as new_visitors,
         count(distinct vid) filter (where ev = 'signup')   as new_players
  from events
  group by first_src
) n on n.first_src = s.kind
order by s.shares desc;


-- 4. Weekly summary: new players, how many came from someone else's share, and tapes played
select date_trunc('week', at at time zone 'America/Los_Angeles')::date               as week_of,
       count(distinct vid) filter (where ev = 'signup')                               as new_players,
       count(distinct vid) filter (where ev = 'signup'
                                     and first_src in ('title', 'mixtape', 'mehfil'))  as from_shares,
       count(distinct player) filter (where ev = 'tape_end')                          as active_players,
       count(*) filter (where ev = 'tape_end')                                        as tapes_played,
       count(*) filter (where ev = 'share')                                           as shares_sent
from events
group by 1
order by 1 desc;


-- 5. Which other websites send visitors
select ref_host, count(distinct vid) as visitors
from events
where ev = 'visit' and ref_host is not null
group by 1
order by 2 desc;
