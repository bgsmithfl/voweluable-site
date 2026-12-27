-- Free player avatars: which ready-made picture each player picked.
-- Run once in Supabase -> SQL Editor. Adds one table. It changes no existing
-- table, player, score or streak. Until it is run, the site shows no avatars.

-- Everyone can see the picks (they show on the leaderboard). A player can set
-- only their own, only from this list, and it goes when their account does.
create table if not exists public.player_avatars (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  avatar text not null check (avatar in ('fox','owl','cat','frog','panda','penguin','bunny','tiger')),
  updated_at timestamptz not null default now()
);
alter table public.player_avatars enable row level security;
revoke all on public.player_avatars from anon, authenticated;
grant select on public.player_avatars to anon, authenticated;
grant insert, update on public.player_avatars to authenticated;
drop policy if exists "avatars: anyone can see" on public.player_avatars;
drop policy if exists "own avatar: add" on public.player_avatars;
drop policy if exists "own avatar: change" on public.player_avatars;
create policy "avatars: anyone can see" on public.player_avatars
  for select to anon, authenticated using (true);
create policy "own avatar: add" on public.player_avatars
  for insert to authenticated with check (user_id = (select auth.uid()));
create policy "own avatar: change" on public.player_avatars
  for update to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
