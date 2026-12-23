-- Property_assets: only a home's owner may list, read, replace, add or delete its files.
-- Before: the policies checked only the bucket (any signed-in host reached every home's
-- files) and there was no DELETE policy (the bin button removed the name, not the file).
-- Proven and re-checked by _tests/storage_owner_rules.py. Backend (service role) unaffected.
--
-- A new home's files are uploaded BEFORE its properties row exists: such a folder belongs
-- to nobody yet, so there the uploader (storage.objects.owner_id) counts as the owner.
--
-- UNDO: drop the four property_assets_* policies, then
--   create policy allow_authenticated_reads on storage.objects for select to authenticated using (bucket_id = 'Property_assets');
--   create policy allow_authenticated_uploads on storage.objects for insert to authenticated with check (bucket_id = 'Property_assets');
--   create policy allow_authenticated_updates on storage.objects for update to authenticated using (bucket_id = 'Property_assets');
--   drop function private.property_folder_free(text);
begin;

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

-- True when no OTHER host owns the home with this id. SECURITY DEFINER because RLS hides
-- other hosts' homes from the caller; it lives outside the API schemas and answers yes/no.
create or replace function private.property_folder_free(folder text)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select auth.uid() is not null
     and case
           when folder ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           then not exists (
             select 1 from public.properties p
             where p.id = folder::uuid and p.owner_id is distinct from auth.uid())
           else false
         end;
$$;
revoke all on function private.property_folder_free(text) from public, anon;
grant execute on function private.property_folder_free(text) to authenticated;

drop policy if exists allow_authenticated_reads on storage.objects;
drop policy if exists allow_authenticated_uploads on storage.objects;
drop policy if exists allow_authenticated_updates on storage.objects;

create policy property_assets_select_own on storage.objects for select to authenticated
using (bucket_id = 'Property_assets' and (
  (storage.foldername(name))[1] in (select p.id::text from public.properties p where p.owner_id = (select auth.uid()))
  or (owner_id = (select auth.uid())::text and private.property_folder_free((storage.foldername(name))[1]))));

create policy property_assets_insert_own on storage.objects for insert to authenticated
with check (bucket_id = 'Property_assets' and private.property_folder_free((storage.foldername(name))[1]));

create policy property_assets_update_own on storage.objects for update to authenticated
using (bucket_id = 'Property_assets' and (
  (storage.foldername(name))[1] in (select p.id::text from public.properties p where p.owner_id = (select auth.uid()))
  or (owner_id = (select auth.uid())::text and private.property_folder_free((storage.foldername(name))[1]))))
with check (bucket_id = 'Property_assets' and private.property_folder_free((storage.foldername(name))[1]));

create policy property_assets_delete_own on storage.objects for delete to authenticated
using (bucket_id = 'Property_assets' and (
  (storage.foldername(name))[1] in (select p.id::text from public.properties p where p.owner_id = (select auth.uid()))
  or (owner_id = (select auth.uid())::text and private.property_folder_free((storage.foldername(name))[1]))));

commit;
