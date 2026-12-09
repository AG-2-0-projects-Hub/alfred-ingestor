-- Live updates for the tables the app already streams (founder CONFIRM, 2026-12-08).
-- The Flutter app subscribes with .stream() to properties, conversations and guests, but the
-- supabase_realtime publication only held messages, so those screens lived on the 10 s poll
-- (a chat turning red reached the dashboard up to 10 s late; the guest's hand-over banner too).
-- Realtime applies the same RLS as reads: hosts get only their own rows (owner_only /
-- "host reads own ..."), a guest JWT only its own booking. The 10 s poll stays as the backstop.
-- Apply: staging first; PROD only at the staging -> main merge, on the founder's "go".

alter publication supabase_realtime add table public.properties, public.conversations, public.guests;
