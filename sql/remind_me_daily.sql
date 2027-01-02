-- "Remind me daily": the one-time question on the site, the button in the
-- announcement email, and the announcement itself.
-- Run once in Supabase -> SQL Editor, after daily_reminders.sql (run that
-- file's send_one function again first, for the $10,000 wording).
-- Running this sends nothing and changes nobody's choice.

-- 1) Who has answered the one-time question, so nobody is asked twice.
create table if not exists public.reminder_answers (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  said_yes boolean not null,
  answered_at timestamptz not null default now()
);
alter table public.reminder_answers enable row level security;
revoke all on public.reminder_answers from anon, authenticated;
grant select, insert on public.reminder_answers to authenticated;
drop policy if exists "own answer: read" on public.reminder_answers;
drop policy if exists "own answer: add" on public.reminder_answers;
create policy "own answer: read" on public.reminder_answers
  for select to authenticated using (user_id = (select auth.uid()));
create policy "own answer: add" on public.reminder_answers
  for insert to authenticated with check (user_id = (select auth.uid()));

-- 2) The "Yes, remind me daily" button (remind.html). The secret in the link
--    belongs to one player and can only switch on that player's reminder.
create or replace function public.email_remind_me(p_token uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare who uuid;
begin
  update public.email_optins set daily_reminder = true, updated_at = now()
  where unsubscribe_token = p_token returning user_id into who;
  if who is null then return false; end if;
  insert into public.reminder_answers (user_id, said_yes) values (who, true)
  on conflict (user_id) do update set said_yes = true, answered_at = now();
  return true;
end $$;
revoke all on function public.email_remind_me(uuid) from public;
grant execute on function public.email_remind_me(uuid) to anon, authenticated;

-- 3) The one-time announcement. One per player, ever.
create table if not exists reminders.announced (
  user_id uuid primary key references auth.users(id) on delete cascade,
  sent_at timestamptz not null default now(),
  request_id bigint
);
alter table reminders.announced enable row level security;

create or replace function reminders.send_news_one(p_email text, p_name text, p_token uuid, p_why text)
returns bigint language plpgsql set search_path = '' as $$
declare
  cfg reminders.settings;
  api_key text;
  play text := 'https://voweluable.com/?utm_source=news-email';
  yes text := 'https://voweluable.com/remind.html?t=' || p_token;
  stop text := 'https://voweluable.com/unsubscribe.html?t=' || p_token;
  hello text := case when coalesce(p_name, '') = '' then 'Hi there,' else 'Hi ' || p_name || ',' end;
  intro text := 'Voweluable, the daily word game where vowels cost fake money, has changed a lot. Come back and give today''s board a try.';
  n1 text := 'Every game now starts with $10,000 in Vowel Bucks, and your savings grew 1,000 times to match.';
  n2 text := 'Spend your savings on a new avatar: a Doctor, a Judge or even an Astronaut.';
  n3 text := 'Save up for a sports car, a yacht or your own island, and show other players what you own.';
  n4 text := 'The top score each day adds $5,000 to that player''s savings.';
  ask text := 'Want a short email each morning when the new board is up?';
begin
  select * into cfg from reminders.settings;
  if cfg.postal_address = '' then raise exception 'Set postal_address in reminders.settings first'; end if;
  select decrypted_secret into api_key from vault.decrypted_secrets where name = 'smtp2go_api_key';
  if api_key is null then raise exception 'Add the smtp2go_api_key secret in Vault first'; end if;
  return net.http_post(
    url := 'https://api.smtp2go.com/v3/email/send',
    headers := jsonb_build_object('Content-Type', 'application/json', 'X-Smtp2go-Api-Key', api_key),
    body := jsonb_build_object(
      'sender', cfg.sender,
      'to', jsonb_build_array(p_email),
      'subject', 'New in Voweluable: $10,000 a day, avatars and Estates',
      'text_body', hello || E'\n\n' || intro || E'\n\n$10,000 a day: ' || n1 || E'\n\nAvatars: ' || n2 ||
        E'\n\nA daily winner bonus: ' || n4 || E'\n\nYour Estate: ' || n3 || E'\n\nIt''s all play money.\n\nPlay today''s board: ' || play || E'\n\n' || ask ||
        E'\nYes, remind me daily: ' || yes || E'\n\n--\n' || p_why || E'\nUnsubscribe: ' || stop || E'\n' || cfg.postal_address,
      'html_body',
        '<div style="font-family:Arial,sans-serif;font-size:16px;line-height:1.5;color:#0B1220;max-width:480px;margin:0 auto;padding:16px">' ||
        '<p>' || reminders.esc(hello) || '</p><p>' || intro || '</p>' ||
        '<p><b>$10,000 a day.</b> ' || n1 || '</p><p><b>Avatars.</b> ' || n2 || '</p><p><b>A daily winner bonus.</b> ' || n4 || '</p><p><b>Your Estate.</b> ' || n3 || '</p><p>It''s all play money.</p>' ||
        '<p><a href="' || play || '" style="display:inline-block;background:#E3B23C;color:#0B1220;font-weight:bold;text-decoration:none;padding:12px 22px;border-radius:10px">Play today''s board</a></p>' ||
        '<div style="background:#FBF3DC;border-radius:10px;padding:16px;margin-top:24px"><p style="margin:0 0 12px">' || ask || '</p>' ||
        '<a href="' || yes || '" style="display:inline-block;background:#FFFFFF;border:2px solid #0B1220;color:#0B1220;font-weight:bold;text-decoration:none;padding:10px 20px;border-radius:10px">Yes, remind me daily</a></div>' ||
        '<p style="font-size:12px;color:#5B6B85;margin-top:28px">' || reminders.esc(p_why) || ' <a href="' || stop || '" style="color:#5B6B85">Unsubscribe</a><br>' ||
        reminders.esc(cfg.postal_address) || '</p></div>',
      'custom_headers', jsonb_build_array(
        jsonb_build_object('header', 'List-Unsubscribe', 'value',
          '<https://voweluable.com/.netlify/functions/unsubscribe?t=' || p_token || '>'),
        jsonb_build_object('header', 'List-Unsubscribe-Post', 'value', 'List-Unsubscribe=One-Click'))
    ));
end $$;

-- p_who has no default, so whoever sends it has to choose:
--   'ticked'    players who ticked "Send me occasional Voweluable emails"
--   'everyone'  every confirmed player except those who have said no to both
--               kinds of email. The privacy policy players joined under limits
--               occasional emails to people who ticked the box, so don't use
--               this unless Brian has decided to.
create or replace function reminders.send_news(p_who text) returns int
language plpgsql set search_path = '' as $$
declare p record; token uuid; n int := 0;
begin
  if p_who is null or p_who not in ('ticked', 'everyone') then raise exception 'Choose ticked or everyone'; end if;
  for p in
    select u.id, u.email, pr.name
    from auth.users u
    left join public.email_optins o on o.user_id = u.id
    left join public.profiles pr on pr.id = u.id
    where u.email_confirmed_at is not null
      and (coalesce(o.opted_in, false) or (p_who = 'everyone' and (o.user_id is null or o.daily_reminder)))
      and not exists (select 1 from reminders.announced a where a.user_id = u.id)
    order by u.created_at limit 50
  loop
    insert into public.email_optins (user_id) values (p.id) on conflict (user_id) do nothing;
    select unsubscribe_token into token from public.email_optins where user_id = p.id;
    insert into reminders.announced (user_id, request_id) values (p.id, reminders.send_news_one(p.email, p.name, token,
      case when p_who = 'ticked' then 'You asked for occasional emails at voweluable.com.'
           else 'You''re getting this one-time email because you have a Voweluable account.' end));
    n := n + 1;
  end loop;
  return n;
end $$;

-- One test copy, to an address you type. Its buttons change nothing.
create or replace function reminders.send_news_test(p_email text) returns bigint language sql set search_path = '' as $$
  select reminders.send_news_one(p_email, 'Tester', gen_random_uuid(), 'You asked for occasional emails at voweluable.com.')
$$;
revoke all on all functions in schema reminders from public, anon, authenticated;
