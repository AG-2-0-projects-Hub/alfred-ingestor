-- The short name guests see for a home (founder PROCEED, 2026-12-10, option A "Suggested after training").
-- Training suggests one from the Airbnb title and fills it only while this is null; the host can change it in the
-- Trained popup or Edit Property. Null = the old chain in guest_auth._resolve_identity (Airbnb title first), so
-- existing properties are unchanged until their host edits or retrains. properties.name stays the host's own label.
-- Apply: staging first; PROD only at the staging -> main merge, on the founder's "go".

alter table public.properties add column if not exists guest_facing_name text;
