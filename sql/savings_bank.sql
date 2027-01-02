-- Savings bank: a player's savings are all the Vowel Bucks left over in their
-- official games. The database adds them up itself, so an old copy of the site
-- can't overwrite a total. Run in Supabase -> SQL Editor just before the
-- matching site update. It changes profiles.savings only: no scores or streaks.
-- If you run this again, run champion_bonus.sql after it: that file adds the
-- daily winner bonuses to savings.
begin;

create or replace function public.set_savings_from_games()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  new.savings := (
    select coalesce(sum(least(greatest(e.leftover_cash, 0), 10)), 0)
    from public.leaderboard_entries e
    where e.user_id = new.id);
  return new;
end $$;

drop trigger if exists savings_from_games on public.profiles;
create trigger savings_from_games
  before insert or update of savings on public.profiles
  for each row execute function public.set_savings_from_games();

-- A new or improved official game refreshes the total through the trigger above.
create or replace function public.bank_leftover()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  update public.profiles set savings = savings where id = new.user_id;
  return null;
end $$;

drop trigger if exists bank_leftover on public.leaderboard_entries;
create trigger bank_leftover
  after insert or update of leftover_cash on public.leaderboard_entries
  for each row execute function public.bank_leftover();

revoke all on function public.set_savings_from_games() from public;
revoke all on function public.bank_leftover() from public;

-- Give every player their full total from past games.
update public.profiles set savings = savings;

commit;

-- Shows the new totals.
select name, savings from public.profiles where savings > 0 order by savings desc;
