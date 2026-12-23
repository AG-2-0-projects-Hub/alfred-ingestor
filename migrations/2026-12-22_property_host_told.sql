-- What the host told Sebastian by hand (typed, spoken, or answered in a conflict
-- question), kept apart from master_json, which every training rebuilds from the
-- listing and files. Each training reads this list and lets it win.
-- Entries: {"at": timestamp, "text": "..."}, oldest first.
-- Staging first; PROD before the backend that reads it ships (training fails without it).
--
-- UNDO: drop function if exists public.append_host_told(uuid, jsonb);
--       alter table public.properties drop column if exists host_told;
alter table public.properties
  add column if not exists host_told jsonb not null default '[]'::jsonb;

-- One atomic append, so two voice notes sent together cannot erase each other.
create or replace function public.append_host_told(p_property_id uuid, p_entries jsonb)
returns void
language sql
set search_path = ''
as $$
  update public.properties set host_told = host_told || p_entries where id = p_property_id;
$$;

revoke execute on function public.append_host_told(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.append_host_told(uuid, jsonb) to service_role;
