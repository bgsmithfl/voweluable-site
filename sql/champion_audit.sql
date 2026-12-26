-- Lets the nightly job check winning words before a record is announced.
-- Shows only finished days, only the winning score, and never an email or user id.
-- Run once in Supabase -> SQL Editor. It changes no scores or players.
create or replace view public.champion_audit as
select hand_number, name, combined_score, word_points, cash_bonus_points,
       leftover_cash, words_found, tile_emojis, rules_version, created_at
from (
  select *, rank() over (partition by hand_number order by combined_score desc) as place
  from public.leaderboard_entries
) ranked
where place = 1
  and hand_number < to_char(now() at time zone 'America/New_York', 'YYYYMMDD')::int;

revoke all on public.champion_audit from anon, authenticated;
grant select on public.champion_audit to anon;
