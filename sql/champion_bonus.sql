-- Daily winner bonus: the top score in each day's official game earns $5,000
-- in play money, added to the winner's savings. Tied winners each get it.
-- Run in Supabase -> SQL Editor, just before the matching site update. It
-- changes no scores or streaks, and pays nothing for days before Jan 1, 2027.
-- Safe to run again.
--
-- Amounts are in thousands, like profiles.savings: 5 shows as $5,000. To change the
-- bonus, change v_bonus below and the rules text in index.html.
begin;

create extension if not exists pg_cron;

-- 1) Days already settled. A day is settled once, so a later score change
--    can't pay it again. Dec 31 goes in first: the bonus starts with Jan 1.
create table if not exists public.champion_bonus_days (
  day date primary key,
  settled_at timestamptz not null default now()
);
alter table public.champion_bonus_days enable row level security;
revoke all on public.champion_bonus_days from anon, authenticated;
insert into public.champion_bonus_days (day)
  select date '2026-12-31'
  where not exists (select 1 from public.champion_bonus_days);

-- 2) Who was paid. Players can see only their own.
create table if not exists public.champion_bonuses (
  hand_number int not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  amount numeric not null check (amount > 0),
  paid_at timestamptz not null default now(),
  primary key (hand_number, user_id)
);
create index if not exists champion_bonuses_user on public.champion_bonuses (user_id);
alter table public.champion_bonuses enable row level security;
revoke all on public.champion_bonuses from anon, authenticated;
grant select on public.champion_bonuses to authenticated;
drop policy if exists "own bonuses: read" on public.champion_bonuses;
create policy "own bonuses: read" on public.champion_bonuses
  for select to authenticated using (user_id = (select auth.uid()));

-- 3) Savings = leftover money from official games (sql/savings_bank.sql) plus
--    bonuses. This replaces the function there.
create or replace function public.set_savings_from_games()
returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  new.savings := (
    select coalesce(sum(least(greatest(e.leftover_cash, 0), 10)), 0)
    from public.leaderboard_entries e
    where e.user_id = new.id)
  + (
    select coalesce(sum(b.amount), 0)
    from public.champion_bonuses b
    where b.user_id = new.id);
  return new;
end $$;
revoke all on function public.set_savings_from_games() from public, anon, authenticated;

-- 4) Settles every finished day that isn't settled yet, so a missed run catches
--    up. The game day follows each player's own clock, so a day is finished at
--    6 AM Eastern, when it is past midnight in Hawaii too.
create or replace function public.pay_champion_bonuses()
returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_last date := ((now() at time zone 'America/New_York') - interval '6 hours')::date - 1;
  v_bonus constant numeric := 5;   -- shows as $5,000
  v_day date;
  v_hand int;
begin
  -- Two runs at once take turns.
  lock table public.champion_bonus_days in share row exclusive mode;
  for v_day in
    select d::date from generate_series(
      (select max(day) + 1 from public.champion_bonus_days)::timestamp,
      v_last::timestamp, interval '1 day') d
  loop
    v_hand := to_char(v_day, 'YYYYMMDD')::int;
    insert into public.champion_bonus_days (day) values (v_day);
    insert into public.champion_bonuses (hand_number, user_id, amount)
      select v_hand, p.id, v_bonus
      from public.leaderboard_entries e
      join public.profiles p on p.id = e.user_id
      where e.hand_number = v_hand and e.combined_score > 0
        and e.combined_score = (select max(t.combined_score) from public.leaderboard_entries t
                                where t.hand_number = v_hand)
      on conflict do nothing;
    -- Adds the bonus to the winner's savings, through the function above.
    update public.profiles set savings = savings
      where id in (select user_id from public.champion_bonuses where hand_number = v_hand);
  end loop;
end $$;
revoke all on function public.pay_champion_bonuses() from public, anon, authenticated;

-- 5) 6:10 AM Eastern all year. The cron clock is UTC, so it runs at both hours:
--    in winter the first run finds nothing to do, in summer the second does.
select cron.schedule('voweluable-champion-bonus', '10 10,11 * * *',
  'select public.pay_champion_bonuses()');

commit;

-- Shows the last settled day, and the daily job.
select (select max(day) from public.champion_bonus_days) as settled_through, jobname, schedule, active
from cron.job where jobname = 'voweluable-champion-bonus';
