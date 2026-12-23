-- The host's chosen app language (B2, _Context/I18N_PLAN_2026-12-17.md; founder "orchestrate this", 2026-12-17).
-- 'es' / 'en' today; a two-letter code so a new language needs only a new ARB file, no migration.
-- Null = follow the browser (es-* -> Spanish, else English). Host alerts (Telegram/email/push) use it too.
-- Written by the host's own session (RLS host_profiles_update_own); not one of the trigger-locked email columns.
-- Apply: staging first; PROD only at the staging -> main merge, on the founder's "go".

alter table public.host_profiles add column if not exists ui_locale text
  check (ui_locale is null or ui_locale ~ '^[a-z]{2}$');
