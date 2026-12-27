-- Counts new players, and how many of them still play a week later.
-- Run once in Supabase -> SQL Editor, after challenge_finishes.sql and BEFORE the
-- matching visits.js goes live (each browser reports a first game only once).
-- Still anonymous: no name, score or visitor id. Changes no scores or players.
--   new-player : a browser's first finished game (official, challenge or practice)
--   week-later : its first game finished 7 or more days after that;
--                days_since_last holds the days since the first game

alter table public.site_visits drop constraint if exists site_visits_stage_check;
alter table public.site_visits add constraint site_visits_stage_check
  check (stage in ('visit','finish','challenge','new-player','week-later'));

-- One row per day of first game and source. Visible only in the Supabase dashboard.
-- For a fair return rate, use rows where a_week_has_passed is true.
create or replace view public.new_players with (security_invoker = true) as
select first_game_day, source,
       count(*) filter (where stage = 'new-player') as new_players,
       count(*) filter (where stage = 'week-later') as still_playing_after_a_week,
       first_game_day <= (now() at time zone 'America/New_York')::date - 7 as a_week_has_passed
from (
  select stage, source,
         (created_at at time zone 'America/New_York')::date
           - case when stage = 'week-later' then coalesce(days_since_last, 7) else 0 end as first_game_day
  from public.site_visits
  where stage in ('new-player','week-later')
) g
group by 1, 2
order by 1 desc, 3 desc;
revoke all on public.new_players from anon, authenticated;
