-- Keeps account details out of public reads of public.profiles.
-- Run in Supabase -> SQL Editor, step 1 before the matching site update and
-- step 2 right after it. It changes no players, scores or streaks.

-- STEP 1: lets the sign-in form check a display name without reading profiles.
-- True when the name is free, or when the email already belongs to a player
-- (they are signing back in and keep their stored name).
create or replace function public.can_use_name(p_name text, p_email text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.profiles where lower(email) = lower(trim(p_email)))
      or not exists (select 1 from public.profiles where lower(name) = lower(trim(p_name)));
$$;
revoke all on function public.can_use_name(text, text) from public;
grant execute on function public.can_use_name(text, text) to anon, authenticated;

-- STEP 2: the site may read only these columns.
revoke select on public.profiles from anon, authenticated;
grant select (id, name, created_at, current_streak, longest_streak, last_played_hand, savings)
  on public.profiles to anon, authenticated;
