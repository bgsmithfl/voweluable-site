-- The Estate: luxury items bought with play-money savings.
-- Run in Supabase -> SQL Editor, AFTER the avatar SQL and just before the
-- matching site update. It changes no savings, scores, streaks or avatars.
-- Safe to run again.
--
-- Prices are in the same units as profiles.savings: thousands of Vowel Bucks,
-- so 25 shows on the site as $25,000.
begin;

-- Avatars and the Estate spend the same savings, so buy_avatar must count both.
do $$ begin
  if position('savings_spent' in pg_get_functiondef('public.buy_avatar(text, numeric)'::regprocedure)) = 0 then
    raise exception 'Run the new avatar SQL first: buy_avatar does not use savings_spent yet';
  end if;
end $$;

-- 1) Every item and its price. The site reads prices from here.
create table if not exists public.estate_items (
  item text primary key,
  price numeric not null check (price > 0)
);
insert into public.estate_items (item, price) values
  ('watch',25),('car',75),('condo',200),('yacht',300),('mansion',500),('island',1000)
on conflict (item) do update set price = excluded.price;
alter table public.estate_items enable row level security;
revoke all on public.estate_items from anon, authenticated;
grant select on public.estate_items to authenticated;
drop policy if exists "estate prices: players can see" on public.estate_items;
create policy "estate prices: players can see" on public.estate_items
  for select to authenticated using (true);

-- 2) Who owns what. Signed-in players can see who owns which item, but not
--    what was paid or when. Rows are added only through buy_estate_item.
create table if not exists public.estate_purchases (
  user_id uuid not null references auth.users(id) on delete cascade,
  item text not null references public.estate_items(item),
  price numeric not null,          -- what they paid, even if the price changes later
  bought_at timestamptz not null default now(),
  primary key (user_id, item)
);
alter table public.estate_purchases enable row level security;
revoke all on public.estate_purchases from anon, authenticated;
grant select (user_id, item) on public.estate_purchases to authenticated;
drop policy if exists "estates: players can see" on public.estate_purchases;
create policy "estates: players can see" on public.estate_purchases
  for select to authenticated using (true);

-- 3) Everything a player has spent, on avatars and the Estate together.
create or replace function public.savings_spent(p_user uuid)
returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select sum(price) from public.avatar_purchases where user_id = p_user), 0)
       + coalesce((select sum(price) from public.estate_purchases where user_id = p_user), 0);
$$;
revoke all on function public.savings_spent(uuid) from public, anon, authenticated;

-- A player's own total, so only they can see what they have left.
create or replace function public.my_savings_spent()
returns numeric
language sql stable security definer
set search_path = ''
as $$ select public.savings_spent(auth.uid()); $$;
revoke all on function public.my_savings_spent() from public, anon, authenticated;
grant execute on function public.my_savings_spent() to authenticated;

-- 4) Buying an item. p_price is the price the player was shown.
--    Returns 'bought', 'owned' (nothing charged), 'price changed' or 'not enough'.
create or replace function public.buy_estate_item(p_item text, p_price numeric)
returns text
language plpgsql security definer
set search_path = ''
as $$
declare
  v_price numeric;
  v_savings numeric;
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  select price into v_price from public.estate_items where item = p_item;
  if not found then raise exception 'no such item for sale'; end if;
  -- The same lock as buy_avatar, so two purchases at once can't spend the same money.
  select savings into v_savings from public.profiles where id = auth.uid() for update;
  if not found then raise exception 'no player profile'; end if;
  if exists (select 1 from public.estate_purchases where user_id = auth.uid() and item = p_item) then
    return 'owned';
  end if;
  if p_price is distinct from v_price then return 'price changed'; end if;
  if coalesce(v_savings, 0) - public.savings_spent(auth.uid()) < v_price then return 'not enough'; end if;
  insert into public.estate_purchases (user_id, item, price) values (auth.uid(), p_item, v_price);
  return 'bought';
end $$;
revoke all on function public.buy_estate_item(text, numeric) from public, anon, authenticated;
grant execute on function public.buy_estate_item(text, numeric) to authenticated;

commit;

-- Shows the price list.
select item, price from public.estate_items order by price;
