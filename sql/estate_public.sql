-- Lets visitors without an account look at Estates.
-- Run in Supabase -> SQL Editor. Safe to run again. Changes no data.
-- They can see which items a player owns and the price list, never what was
-- paid or when. Buying still needs an account.
begin;

grant select on public.estate_items to anon;
drop policy if exists "estate prices: players can see" on public.estate_items;
drop policy if exists "estate prices: everyone can see" on public.estate_items;
create policy "estate prices: everyone can see" on public.estate_items
  for select to anon, authenticated using (true);

grant select (user_id, item) on public.estate_purchases to anon;
drop policy if exists "estates: players can see" on public.estate_purchases;
drop policy if exists "estates: everyone can see" on public.estate_purchases;
create policy "estates: everyone can see" on public.estate_purchases
  for select to anon, authenticated using (true);

commit;

-- Shows the price list the way a visitor sees it.
set role anon;
select item, price from public.estate_items order by price;
reset role;
