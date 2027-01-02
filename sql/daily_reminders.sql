-- Daily reminder emails, for people who asked for them. Sending starts OFF.
-- Run once in Supabase -> SQL Editor, after traffic_and_optins.sql.
-- It changes no scores, players or streaks, and sends nothing.
--
-- To switch it on later:
--   1. Integrations -> Vault -> add a secret named  smtp2go_api_key
--   2. update reminders.settings set postal_address = 'Your mailing address';
--      (US law asks for one in this kind of email.)
--   3. select reminders.send_test('you@example.com');   -- one test email
--   4. update reminders.settings set sending = true;
-- To stop:  update reminders.settings set sending = false;

create extension if not exists pg_net;
create extension if not exists pg_cron;

-- 1) The daily reminder is its own choice, separate from occasional emails.
alter table public.email_optins alter column opted_in set default false;
alter table public.email_optins add column if not exists daily_reminder boolean not null default false;
alter table public.email_optins add column if not exists unsubscribe_token uuid not null default gen_random_uuid();
create unique index if not exists email_optins_token on public.email_optins (unsubscribe_token);

-- 2) Settings and a record of what was sent, visible only in the dashboard.
create schema if not exists reminders;
revoke all on schema reminders from public, anon, authenticated;
create table if not exists reminders.settings (
  only_row boolean primary key default true check (only_row),
  sending boolean not null default false,
  sender text not null default 'Voweluable <reminders@voweluable.com>',
  postal_address text not null default '',
  daily_cap int not null default 20 check (daily_cap between 1 and 1000)
);
insert into reminders.settings default values on conflict do nothing;
create table if not exists reminders.sent (
  user_id uuid not null references auth.users(id) on delete cascade,
  sent_on date not null,
  request_id bigint,   -- matches net._http_response.id for a few hours
  primary key (user_id, sent_on)
);
alter table reminders.settings enable row level security;
alter table reminders.sent enable row level security;

-- 3) Builds one email and hands it to SMTP2GO.
create or replace function reminders.send_one(p_email text, p_name text, p_streak int, p_token uuid, p_day date)
returns bigint language plpgsql set search_path = '' as $$
declare
  cfg reminders.settings;
  api_key text;
  game text := '#' || to_char(p_day, 'YYDDD');
  play text := 'https://voweluable.com/?utm_source=reminder-email';
  stop text := 'https://voweluable.com/unsubscribe.html?t=' || p_token;
  hello text := case when coalesce(p_name, '') = '' then 'Hi there,' else 'Hi ' || p_name || ',' end;
  line text := case when p_streak >= 1
    then 'Today''s board is up. Play before midnight to make your streak ' || (p_streak + 1) || ' days.'
    else 'Today''s board is up. You have $10,000 in Vowel Bucks and 3 minutes.' end;
  why text := 'You asked for this daily reminder at voweluable.com.';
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
      'subject', 'Voweluable ' || game || ' is up',
      'text_body', hello || E'\n\n' || line || E'\n\nPlay: ' || play || E'\n\n--\n' || why ||
        E'\nUnsubscribe: ' || stop || E'\n' || cfg.postal_address,
      'html_body',
        '<div style="font-family:Arial,sans-serif;font-size:16px;line-height:1.5;color:#0B1220;max-width:480px;margin:0 auto;padding:16px">' ||
        '<p>' || reminders.esc(hello) || '</p><p>' || reminders.esc(line) || '</p>' ||
        '<p><a href="' || play || '" style="display:inline-block;background:#E3B23C;color:#0B1220;font-weight:bold;text-decoration:none;padding:12px 22px;border-radius:10px">Play Voweluable ' || game || '</a></p>' ||
        '<p style="font-size:12px;color:#5B6B85;margin-top:28px">' || why || ' <a href="' || stop || '" style="color:#5B6B85">Unsubscribe</a><br>' ||
        reminders.esc(cfg.postal_address) || '</p></div>',
      'custom_headers', jsonb_build_array(
        jsonb_build_object('header', 'List-Unsubscribe', 'value',
          '<https://voweluable.com/.netlify/functions/unsubscribe?t=' || p_token || '>'),
        jsonb_build_object('header', 'List-Unsubscribe-Post', 'value', 'List-Unsubscribe=One-Click'))
    ));
end $$;

create or replace function reminders.esc(t text) returns text language sql immutable set search_path = '' as $$
  select replace(replace(replace(replace(t, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;')
$$;

-- 4) The morning run. Skips anyone who already played today, was already
--    reminded today, or hasn't played (or changed their choice) in 14 days.
--    Over the cap, whoever has waited longest goes first.
create or replace function reminders.send_daily() returns int
language plpgsql set search_path = '' as $$
declare
  today date := (now() at time zone 'America/New_York')::date;
  hn int := to_char(today, 'YYYYMMDD')::int;
  p record;
  n int := 0;
begin
  if not (select sending from reminders.settings) then return 0; end if;
  for p in
    select o.user_id, u.email, pr.name, o.unsubscribe_token,
      case when pr.last_played_hand = to_char(today - 1, 'YYYYMMDD')::int then pr.current_streak else 0 end as streak
    from public.email_optins o
    join auth.users u on u.id = o.user_id and u.email_confirmed_at is not null
    left join public.profiles pr on pr.id = o.user_id
    where o.daily_reminder
      and coalesce(pr.last_played_hand, 0) <> hn
      and (o.updated_at > now() - interval '14 days'
           or pr.last_played_hand >= to_char(today - 14, 'YYYYMMDD')::int)
      and not exists (select 1 from reminders.sent s where s.user_id = o.user_id and s.sent_on = today)
    order by (select max(s.sent_on) from reminders.sent s where s.user_id = o.user_id) nulls first, o.updated_at
    limit (select daily_cap from reminders.settings)
  loop
    insert into reminders.sent (user_id, sent_on, request_id)
    values (p.user_id, today, reminders.send_one(p.email, p.name, p.streak, p.unsubscribe_token, today));
    n := n + 1;
  end loop;
  return n;
end $$;

-- One test email, to an address you type. Its unsubscribe link changes nothing.
create or replace function reminders.send_test(p_email text) returns bigint language sql set search_path = '' as $$
  select reminders.send_one(p_email, 'Tester', 3, gen_random_uuid(), (now() at time zone 'America/New_York')::date)
$$;
revoke all on all functions in schema reminders from public, anon, authenticated;

-- 5) What the website may call: is sending on, and unsubscribe by secret link.
create or replace function public.reminders_sending() returns boolean
language sql stable security definer set search_path = '' as $$ select sending from reminders.settings $$;
create or replace function public.email_unsubscribe(p_token uuid) returns void
language sql security definer set search_path = '' as $$
  update public.email_optins set opted_in = false, daily_reminder = false, updated_at = now()
  where unsubscribe_token = p_token
$$;
revoke all on function public.reminders_sending(), public.email_unsubscribe(uuid) from public;
grant execute on function public.reminders_sending(), public.email_unsubscribe(uuid) to anon, authenticated;

-- 6) 8:10 AM Eastern all year: the cron clock is UTC, so try both hours and
--    act on the one that is 8 AM in New York.
select cron.schedule('voweluable-daily-reminder', '10 12,13 * * *',
  $$select reminders.send_daily() where extract(hour from now() at time zone 'America/New_York') = 8$$);
