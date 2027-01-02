-- Avatar shop: extra avatars bought with play-money savings.
-- Run in Supabase -> SQL Editor, after savings_bank.sql and just before the
-- matching site update. It changes no savings, scores or streaks.
-- Safe to run again.
--
-- Amounts are in thousands: a price of 10 shows on the site as $10,000.
--
-- The professions replaced the first set of avatars, the animals. Section 3
-- gives back what anyone paid for an animal and moves its wearer to Teacher.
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
  ('teacher',0),('chef',0),('farmer',0),('barber',0),
  ('builder',10),('mechanic',10),('artist',10),('musician',10),
  ('coder',25),('reporter',25),('detective',25),('scientist',25),
  ('doctor',75),('lawyer',75),('dentist',75),('pilot',75),
  ('judge',200),('banker',200),('astronaut',200),('ceo',200)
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

-- 3) Swap the animals for professions. Money to spend is savings minus what is
--    in avatar_purchases, so taking a purchase out of it is the refund. Each
--    refund is kept in avatar_refunds, which players can't see.
create table if not exists public.avatar_refunds (
  user_id uuid not null references auth.users(id) on delete cascade,
  avatar text not null,
  price numeric not null,
  bought_at timestamptz not null,
  refunded_at timestamptz not null default now(),
  primary key (user_id, avatar)
);
alter table public.avatar_refunds enable row level security;
revoke all on public.avatar_refunds from anon, authenticated;

create temp table animals on commit drop as
  select unnest(array['fox','owl','cat','frog','panda','penguin','bunny','tiger',
    'koala','raccoon','hedgehog','shark','lion','octopus','dinosaur','wolf',
    'dragon','unicorn','bigfoot','snowman']) as avatar;
-- Nobody can buy or change an avatar halfway through the swap.
lock table public.avatar_purchases, public.player_avatars in share row exclusive mode;
insert into public.avatar_refunds (user_id, avatar, price, bought_at)
  select user_id, avatar, price, bought_at from public.avatar_purchases
  where avatar in (select avatar from animals)
  on conflict do nothing;
delete from public.avatar_purchases where avatar in (select avatar from animals);
alter table public.player_avatars drop constraint if exists player_avatars_avatar_check;
update public.player_avatars set avatar = 'teacher', updated_at = now()
  where avatar in (select avatar from animals);
delete from public.avatars where avatar in (select avatar from animals);

-- 4) Wearing one: any free avatar, or one you own.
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

-- 5) Everything a player has spent from their savings. Luxury items
--    (estate_purchases) count too, once that table exists.
create or replace function public.savings_spent(p_user uuid)
returns numeric
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_spent numeric;
  v_estate numeric := 0;
begin
  select coalesce(sum(price), 0) into v_spent from public.avatar_purchases where user_id = p_user;
  if to_regclass('public.estate_purchases') is not null then
    execute 'select coalesce(sum(price), 0) from public.estate_purchases where user_id = $1'
      into v_estate using p_user;
  end if;
  return v_spent + v_estate;
end $$;
revoke all on function public.savings_spent(uuid) from public, anon, authenticated;

-- 6) Buying one, and putting it on. p_price is the price the player was shown.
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
  if coalesce(v_savings, 0) - public.savings_spent(auth.uid()) < v_price then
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

-- Shows the price list, and how many purchases were given back.
select avatar, price, (select count(*) from public.avatar_refunds) as refunds
from public.avatars order by price, avatar;
