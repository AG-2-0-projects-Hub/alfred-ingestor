-- 2026-12-07 - Phone alerts by web push: one row per host device
--
-- STATUS
--   staging (gcxxilzfhwlsjcvtpsvj) : APPLIED via MCP 2026-12-07
--   prod    (ylaooctefesedrecshic) : pending - apply at the staging -> main merge that carries web push,
--                                    only on the founder's explicit "go"
--
-- Every migration must be applied to BOTH projects (post-split rule, CONTEXT.md),
-- and a git merge does NOT carry it (MERGE_TO_MAIN_PROTOCOL.md).
--
-- WHY
--   Host escalation alerts reached Telegram and email only; the dashboard's browser
--   notification needs the tab open. Web push reaches a phone with Chrome closed,
--   but the backend must remember each device's push address to send to it.
--   QUEUE.md 🎯 "Host alerts on the phone from the installed app"; FMEA approved
--   by the founder 2026-12-07 (18 rows, this session).
--
--   push_subscriptions - one row per browser/device that turned "Phone alerts" on.
--     endpoint      the push service URL for that device (unique: a device that
--                   subscribes again, or under another host, updates the same row)
--     p256dh, auth  the device's encryption keys (from PushSubscription.toJSON())
--     last_success_at  set on every delivered push; rows the push service answers
--                   404/410 for are deleted by the backend.
--   Only the backend (service role) touches this table: RLS on, no policy, no
--   grant for anon/authenticated - same pattern as waitlist_signups.
--
-- REVERSIBILITY
--   Purely additive: drop table public.push_subscriptions;


-- -- DDL ----------------------------------------------------------------------

create table if not exists public.push_subscriptions (
  id               uuid primary key default gen_random_uuid(),
  host_id          uuid not null references auth.users(id) on delete cascade,
  endpoint         text not null,
  p256dh           text not null,
  auth             text not null,
  user_agent       text,
  created_at       timestamptz not null default now(),
  last_success_at  timestamptz,
  constraint push_subscriptions_endpoint_shape
    check (endpoint like 'https://%' and length(endpoint) <= 1000),
  constraint push_subscriptions_keys_len
    check (length(p256dh) <= 200 and length(auth) <= 100),
  constraint push_subscriptions_user_agent_len
    check (user_agent is null or length(user_agent) <= 300)
);

create unique index if not exists push_subscriptions_endpoint_key
  on public.push_subscriptions (endpoint);
create index if not exists push_subscriptions_host_id_idx
  on public.push_subscriptions (host_id);

alter table public.push_subscriptions enable row level security;
revoke all on public.push_subscriptions from anon, authenticated;


-- -- VERIFY - run separately, read-only. Expect PASS, PASS.
--
-- select 'table + rls' as check,
--        case when relrowsecurity then 'PASS' else 'FAIL' end
--   from pg_class where oid = 'public.push_subscriptions'::regclass
-- union all
-- select 'no client grants',
--        case when count(*) = 0 then 'PASS' else 'FAIL' end
--   from information_schema.role_table_grants
--  where table_name = 'push_subscriptions' and grantee in ('anon', 'authenticated');
