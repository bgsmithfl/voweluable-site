-- Avatar shop: extra avatars bought with play-money savings.
-- Run in Supabase -> SQL Editor, after savings_bank.sql and just before the
-- matching site update. It changes no savings, scores, streaks or picks.
-- Safe to run again.
--
-- Lifetime savings (profiles.savings) never go down. What a player can spend
-- is their lifetime savings minus the prices they have already paid.
begin;

-- 1) Every avatar and its price. 0 = free. The site reads prices from here.
create table if not exists public.avatars (
  avatar text primary key,
  price numeric not null check (price >= 0)
);
insert into public.avatars (avatar, price) values
  ('fox',0),('owl',0),('cat',0),('frog',0),
  ('panda',10),('penguin',10),('bunny',10),('tiger',10),
  ('koala',25),('raccoon',25),('hedgehog',25),('shark',25),
  ('lion',75),('octopus',75),('dinosaur',75),('wolf',75),
  ('dragon',200),('unicorn',200),('bigfoot',200),('snowman',200)
on conflict (avatar) do update set price = excluded.price;
alter table public.avatars enable row level security;
revoke all on public.avatars from anon, authenticated;
grant select on public.avatars to anon, authenticated;
drop policy if exists "avatar prices: anyone can see" on public.avatars;
create policy "avatar prices: anyone can see" on public.avatars
  for select to anon, authenticated using (true);

-- 2) Who bought what. Players can see only their own, and can add to it only
--    through buy_avatar below. It goes when their account does.
create table if not exists public.avatar_purchases (
  user_id uuid not null references auth.users(id) on delete cascade,
  avatar text not null references public.avatars(avatar),
  price numeric not null,          -- what they paid, even if the price changes later
  bought_at timestamptz not null default now(),
  primary key (user_id, avatar)
);
alter table public.avatar_purchases enable row level security;
revoke all on public.avatar_purchases from anon, authenticated;
grant select on public.avatar_purchases to authenticated;
drop policy if exists "own purchases: read" on public.avatar_purchases;
create policy "own purchases: read" on public.avatar_purchases
  for select to authenticated using (user_id = (select auth.uid()));

-- Anyone already wearing an avatar that now has a price keeps it, at no charge.
insert into public.avatar_purchases (user_id, avatar, price)
select w.user_id, w.avatar, 0 from public.player_avatars w
join public.avatars a on a.avatar = w.avatar and a.price > 0
on conflict do nothing;

-- 3) Wearing one: any free avatar, or one you own.
alter table public.player_avatars drop constraint if exists player_avatars_avatar_check;
alter table public.player_avatars drop constraint if exists player_avatars_avatar_fkey;
alter table public.player_avatars add constraint player_avatars_avatar_fkey
  foreign key (avatar) references public.avatars(avatar);
drop policy if exists "own avatar: add" on public.player_avatars;
drop policy if exists "own avatar: change" on public.player_avatars;
create policy "own avatar: add" on public.player_avatars
  for insert to authenticated with check (
    user_id = (select auth.uid())
    and (exists (select 1 from public.avatars a where a.avatar = player_avatars.avatar and a.price = 0)
      or exists (select 1 from public.avatar_purchases p
                 where p.user_id = player_avatars.user_id and p.avatar = player_avatars.avatar)));
create policy "own avatar: change" on public.player_avatars
  for update to authenticated using (user_id = (select auth.uid())) with check (
    user_id = (select auth.uid())
    and (exists (select 1 from public.avatars a where a.avatar = player_avatars.avatar and a.price = 0)
      or exists (select 1 from public.avatar_purchases p
                 where p.user_id = player_avatars.user_id and p.avatar = player_avatars.avatar)));

-- 4) Buying one, and putting it on. p_price is the price the player was shown.
--    Returns 'bought', 'owned' (nothing charged), 'price changed' or 'not enough'.
create or replace function public.buy_avatar(p_avatar text, p_price numeric)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  v_price numeric;
  v_savings numeric;
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  select price into v_price from public.avatars where avatar = p_avatar and price > 0;
  if not found then raise exception 'no such avatar for sale'; end if;
  -- Locks the player's row, so two purchases at once can't spend the same money.
  select savings into v_savings from public.profiles where id = auth.uid() for update;
  if not found then raise exception 'no player profile'; end if;
  if exists (select 1 from public.avatar_purchases where user_id = auth.uid() and avatar = p_avatar) then
    return 'owned';
  end if;
  if p_price is distinct from v_price then return 'price changed'; end if;
  if coalesce(v_savings, 0) - (select coalesce(sum(price), 0) from public.avatar_purchases
                               where user_id = auth.uid()) < v_price then
    return 'not enough';
  end if;
  insert into public.avatar_purchases (user_id, avatar, price) values (auth.uid(), p_avatar, v_price);
  insert into public.player_avatars (user_id, avatar) values (auth.uid(), p_avatar)
    on conflict (user_id) do update set avatar = excluded.avatar, updated_at = now();
  return 'bought';
end $$;
revoke all on function public.buy_avatar(text, numeric) from public, anon, authenticated;
grant execute on function public.buy_avatar(text, numeric) to authenticated;

commit;

-- Shows the price list.
select avatar, price from public.avatars order by price, avatar;
