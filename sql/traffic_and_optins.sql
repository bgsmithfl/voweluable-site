-- Visitor counts and the email opt-in list.
-- Run once in Supabase -> SQL Editor. Adds two tables and one view.
-- It changes no scores, players or existing tables.

-- 1) Anonymous visit counts: which site or link sent someone, and how far they got.
--    No name, email, IP address or visitor id is stored.
create table if not exists public.site_visits (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  stage text not null check (stage in ('visit','finish')),
  source text not null check (source ~ '^[a-z0-9._-]{1,60}$'),
  page text not null check (char_length(page) between 1 and 80),
  days_since_last int check (days_since_last between 0 and 3650)
);
alter table public.site_visits enable row level security;
revoke all on public.site_visits from anon, authenticated;
grant insert (stage, source, page, days_since_last) on public.site_visits to anon, authenticated;
drop policy if exists "anyone can add a visit" on public.site_visits;
create policy "anyone can add a visit" on public.site_visits
  for insert to anon, authenticated with check (true);

-- 2) Players who ticked the box to get Voweluable emails. Each player can see
--    and change only their own choice, and it goes when their account does.
create table if not exists public.email_optins (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  opted_in boolean not null,
  updated_at timestamptz not null default now()
);
alter table public.email_optins enable row level security;
revoke all on public.email_optins from anon, authenticated;
grant select, insert, update on public.email_optins to authenticated;
drop policy if exists "own opt-in: read" on public.email_optins;
drop policy if exists "own opt-in: add" on public.email_optins;
drop policy if exists "own opt-in: change" on public.email_optins;
create policy "own opt-in: read" on public.email_optins
  for select to authenticated using (user_id = (select auth.uid()));
create policy "own opt-in: add" on public.email_optins
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy "own opt-in: change" on public.email_optins
  for update to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- 3) Weekly summary, visible only in the Supabase dashboard.
create or replace view public.traffic_weekly with (security_invoker = true) as
select date_trunc('week', created_at at time zone 'America/New_York')::date as week_starting,
       source,
       count(*) filter (where stage = 'visit') as visits,
       count(*) filter (where stage = 'visit' and days_since_last is null) as first_visits,
       count(*) filter (where stage = 'visit' and days_since_last = 1) as back_next_day,
       count(*) filter (where stage = 'finish') as official_games_finished
from public.site_visits
group by 1, 2
order by 1 desc, 3 desc;
revoke all on public.traffic_weekly from anon, authenticated;
