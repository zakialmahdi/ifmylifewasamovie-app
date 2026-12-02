-- ============================================================================
-- If My Life Was a Movie... — Supabase Push Notification Triggers & Daily Cron
-- Prerequisites:
--   1. Run supabase/schema.sql first (creates device_push_tokens & reminder cols).
--   2. Deploy supabase/functions/send-push (--no-verify-jwt) with secrets:
--        FIREBASE_SERVICE_ACCOUNT_JSON
--        PUSH_WEBHOOK_SECRET
--   3. Store the exact same PUSH_WEBHOOK_SECRET in Supabase Vault ONCE:
--        select vault.create_secret('YOUR_LONG_RANDOM_SECRET', 'push_webhook_secret');
--   4. Run this script in Supabase Dashboard -> SQL Editor -> New Query.
-- ============================================================================

create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron with schema extensions;

-- 1. Helper: safely resolve a user's IANA timezone name (falls back to UTC)
create or replace function private.safe_timezone(p_tz text)
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
  v_tz text := nullif(btrim(p_tz), '');
begin
  if v_tz is null then
    return 'UTC';
  end if;
  if exists (select 1 from pg_catalog.pg_timezone_names where name = v_tz) then
    return v_tz;
  end if;
  return 'UTC';
end;
$$;

-- 2. Helper: read push webhook secret from Supabase Vault (returns null if unconfigured)
create or replace function private.get_push_webhook_secret()
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_secret text;
begin
  select decrypted_secret
  into v_secret
  from vault.decrypted_secrets
  where name = 'push_webhook_secret'
  order by created_at desc
  limit 1;

  return nullif(btrim(v_secret), '');
exception when others then
  return null;
end;
$$;

-- 3. Helper: fire-and-forget HTTP POST to the send-push Edge Function via pg_net
create or replace function private.notify_push_edge_function(p_payload jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_secret text := private.get_push_webhook_secret();
begin
  -- Gracefully skip until push_webhook_secret is stored in Vault so normal app
  -- inserts (cheers/friendships) never fail before push setup is completed.
  if v_secret is null then
    return;
  end if;

  perform net.http_post(
    url := 'https://lwsmapszfcwzauoohvhc.supabase.co/functions/v1/send-push',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-push-secret', v_secret
    ),
    body := p_payload
  );
exception when others then
  -- Never block DB writes if pg_net request queueing hits a transient error.
  null;
end;
$$;

-- 4. Trigger: Instant push when someone cheers a scene
create or replace function private.trg_scene_cheer_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.notify_push_edge_function(
    jsonb_build_object(
      'type', 'scene_cheer',
      'scene_id', new.scene_id,
      'cheerer_id', new.user_id
    )
  );
  return new;
end;
$$;

drop trigger if exists trg_push_on_scene_cheer on public.scene_cheers;
create trigger trg_push_on_scene_cheer
  after insert on public.scene_cheers
  for each row execute function private.trg_scene_cheer_push();

-- 5. Trigger: Instant push on friend invite sent or accepted
create or replace function private.trg_friendship_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' and new.status = 'pending' then
    perform private.notify_push_edge_function(
      jsonb_build_object(
        'type', 'friend_request',
        'friendship_id', new.id,
        'requester_id', new.requester_id,
        'addressee_id', new.addressee_id
      )
    );
  elsif tg_op = 'UPDATE' and old.status is distinct from 'accepted' and new.status = 'accepted' then
    perform private.notify_push_edge_function(
      jsonb_build_object(
        'type', 'friend_accepted',
        'friendship_id', new.id,
        'requester_id', new.requester_id,
        'addressee_id', new.addressee_id
      )
    );
  end if;
  return new;
end;
$$;

drop trigger if exists trg_push_on_friendship_change on public.friendships;
create trigger trg_push_on_friendship_change
  after insert or update on public.friendships
  for each row execute function private.trg_friendship_push();

-- 6. Cron Dispatcher: Server-scheduled daily soundtrack reminders
create or replace function private.dispatch_due_daily_reminders()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_recipients jsonb;
begin
  with candidate_users as (
    select
      p.id as user_id,
      (now() at time zone private.safe_timezone(p.reminder_timezone)) as local_ts,
      make_time(
        least(greatest(p.reminder_hour, 0), 23),
        least(greatest(p.reminder_minute, 0), 59),
        0
      ) as target_time
    from public.profiles p
    where p.daily_reminder = true
      and exists (
        select 1
        from public.device_push_tokens t
        where t.user_id = p.id
      )
  ),
  due_users as (
    select
      c.user_id,
      c.local_ts::date as local_date
    from candidate_users c
    join public.profiles p on p.id = c.user_id
    where c.local_ts::time >= c.target_time
      and c.local_ts::time < (c.target_time + interval '30 minutes')
      and p.last_daily_reminder_sent_date is distinct from c.local_ts::date
      and not exists (
        select 1
        from public.scenes s
        where s.user_id = c.user_id
          and s.scene_date = c.local_ts::date
      )
  ),
  claimed as (
    update public.profiles p
    set last_daily_reminder_sent_date = d.local_date
    from due_users d
    where p.id = d.user_id
      and p.last_daily_reminder_sent_date is distinct from d.local_date
    returning p.id as user_id, d.local_date::text as local_date
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'user_id', user_id,
        'local_date', local_date
      )
    ),
    '[]'::jsonb
  )
  into v_recipients
  from claimed;

  -- 0 Edge Function invocations unless at least 1 user is actually due right now
  if jsonb_array_length(v_recipients) > 0 then
    perform private.notify_push_edge_function(
      jsonb_build_object(
        'type', 'daily_reminder',
        'recipients', v_recipients
      )
    );
  end if;
end;
$$;

-- Idempotently schedule pg_cron every minute
do $$
declare
  v_job record;
begin
  for v_job in
    select jobid from cron.job where jobname = 'daily-soundtrack-reminders'
  loop
    perform cron.unschedule(v_job.jobid);
  end loop;

  perform cron.schedule(
    'daily-soundtrack-reminders',
    '* * * * *',
    $cron$select private.dispatch_due_daily_reminders();$cron$
  );
end $$;
