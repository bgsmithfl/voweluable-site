-- Counts finished challenge games next to finished official games.
-- Run once in Supabase -> SQL Editor, after traffic_and_optins.sql.
-- Still anonymous: no name, score or visitor id. Changes no scores or players.

alter table public.site_visits drop constraint if exists site_visits_stage_check;
alter table public.site_visits add constraint site_visits_stage_check
  check (stage in ('visit','finish','challenge'));

create or replace view public.traffic_weekly with (security_invoker = true) as
select date_trunc('week', created_at at time zone 'America/New_York')::date as week_starting,
       source,
       count(*) filter (where stage = 'visit') as visits,
       count(*) filter (where stage = 'visit' and days_since_last is null) as first_visits,
       count(*) filter (where stage = 'visit' and days_since_last = 1) as back_next_day,
       count(*) filter (where stage = 'finish') as official_games_finished,
       count(*) filter (where stage = 'challenge') as challenge_games_finished
from public.site_visits
group by 1, 2
order by 1 desc, 3 desc;
revoke all on public.traffic_weekly from anon, authenticated;
