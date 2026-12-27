-- Challenge scores: a separate list for each past day, first try only.
-- Run once in Supabase -> SQL Editor, before the matching site update.
-- Adds one table and three functions. It changes no existing table, score,
-- champion or streak.

-- One row per player per past board. It is added when the round STARTS, so
-- reloading the page cannot buy a second first try. Nobody can read or write
-- the table directly; the functions below are the only way in.
create table if not exists public.challenge_scores (
  hand_number int not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  score int,
  words_found text[],
  leftover_cash numeric,
  primary key (hand_number, user_id)
);
alter table public.challenge_scores enable row level security;
revoke all on public.challenge_scores from public, anon, authenticated;

-- 1) A signed-in player starts a past board. Returns:
--    'counted' = first try, 'repeat' = tried before,
--    'played'  = has an official score that day, 'closed' = day not over yet.
create or replace function public.challenge_start(p_hand int)
returns text
language plpgsql security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  if p_hand < 20260806
     or p_hand >= to_char(now() at time zone 'America/New_York', 'YYYYMMDD')::int
     or to_char(to_date(p_hand::text, 'YYYYMMDD'), 'YYYYMMDD') <> p_hand::text then
    return 'closed';
  end if;
  if exists (select 1 from public.leaderboard_entries
             where hand_number = p_hand and user_id = auth.uid()) then
    return 'played';
  end if;
  insert into public.challenge_scores (hand_number, user_id)
  values (p_hand, auth.uid())
  on conflict do nothing;
  return case when found then 'counted' else 'repeat' end;
end $$;

-- 2) Saves the result of that first try, once. The score is worked out here
--    from the words, so the page cannot simply send a number.
create or replace function public.challenge_finish(p_hand int, p_words text[], p_leftover numeric)
returns int
language plpgsql security definer
set search_path = ''
as $$
declare
  v_words text[];
  v_score int;
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  select array_agg(distinct lower(w)) into v_words from unnest(p_words) w;
  if v_words is null then return null; end if;             -- no words, nothing to list
  if cardinality(v_words) > 1000 or p_leftover is null or p_leftover not between 0 and 10
     or exists (select 1 from unnest(v_words) w where w is null or w !~ '^[a-z]{3,7}$')
     or (select count(distinct c) from unnest(v_words) w, regexp_split_to_table(w, '') c) > 7 then
    raise exception 'that result does not add up';
  end if;
  select sum(case length(w) when 3 then 10 when 4 then 25 when 5 then 50 when 6 then 90 else 150 end)
    into v_score from unnest(v_words) w;
  v_score := v_score + case when p_leftover >= 5 then 25 when p_leftover >= 4 then 13
                            when p_leftover >= 3 then 5 else 0 end;
  -- A round lasts 3 minutes; the slack is for a slow connection at the start.
  update public.challenge_scores
     set score = v_score, words_found = v_words, leftover_cash = p_leftover, finished_at = now()
   where hand_number = p_hand and user_id = auth.uid()
     and score is null and started_at < now() - interval '150 seconds';
  if not found then return null; end if;
  return v_score;
end $$;

-- 3) The public list for one day: names and scores only, no email or user id.
create or replace function public.challenge_board(p_hand int)
returns table (place int, name text, score int, is_me boolean)
language sql stable security definer
set search_path = ''
as $$
  select (rank() over (order by c.score desc))::int, p.name::text, c.score,
         coalesce(c.user_id = auth.uid(), false)
  from public.challenge_scores c
  join public.profiles p on p.id = c.user_id
  where c.hand_number = p_hand and c.score is not null
  order by c.score desc, c.finished_at
  limit 100;
$$;

revoke all on function public.challenge_start(int) from public, anon, authenticated;
revoke all on function public.challenge_finish(int, text[], numeric) from public, anon, authenticated;
revoke all on function public.challenge_board(int) from public, anon, authenticated;
grant execute on function public.challenge_start(int) to authenticated;
grant execute on function public.challenge_finish(int, text[], numeric) to authenticated;
grant execute on function public.challenge_board(int) to anon, authenticated;
