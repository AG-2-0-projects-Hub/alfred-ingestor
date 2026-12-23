-- R4 (restyle, property page): the cover photo a host picks from a home's own
-- scraped photos. NULL = nobody picked; the scrape's own cover is used, as before.
-- Staging first; PROD before the frontend that reads it ships.
--
-- UNDO: alter table public.properties drop column if exists main_photo_url;
alter table public.properties
  add column if not exists main_photo_url text;
