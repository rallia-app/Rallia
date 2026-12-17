-- Rate limit for the email fallback send-notification uses when a player has no
-- working push token. One row per (recipient, scope), e.g. a chat conversation.

create table if not exists public.notification_email_throttle (
  user_id uuid not null references auth.users (id) on delete cascade,
  scope_key text not null,
  last_sent_at timestamptz not null default now(),
  primary key (user_id, scope_key)
);

alter table public.notification_email_throttle enable row level security;

revoke all on table public.notification_email_throttle from public, anon, authenticated;
grant select, insert, update, delete on table public.notification_email_throttle to service_role;

comment on table public.notification_email_throttle is
  'Last fallback email per recipient and scope. Written only by claim_notification_email_slot.';

-- Atomic check-and-claim: true when no email went out for this scope within
-- p_min_interval (and records now), false otherwise. Concurrent callers for the
-- same scope cannot both win.
create or replace function public.claim_notification_email_slot(
  p_user_id uuid,
  p_scope_key text,
  p_min_interval interval
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_claimed boolean;
begin
  insert into public.notification_email_throttle as t (user_id, scope_key, last_sent_at)
  values (p_user_id, p_scope_key, now())
  on conflict (user_id, scope_key) do update
    set last_sent_at = excluded.last_sent_at
    where t.last_sent_at <= now() - p_min_interval
  returning true into v_claimed;

  return coalesce(v_claimed, false);
end;
$$;

revoke all on function public.claim_notification_email_slot(uuid, text, interval) from public, anon, authenticated;
grant execute on function public.claim_notification_email_slot(uuid, text, interval) to service_role;

comment on function public.claim_notification_email_slot(uuid, text, interval) is
  'Claims the fallback-email slot for (user, scope) if the last one is older than p_min_interval. Service role only.';
