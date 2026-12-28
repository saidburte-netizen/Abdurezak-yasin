-- Service role access for Edge Functions.
--
-- On new Supabase projects the service_role may not have usage on the public
-- schema or access to its tables and sequences by default, which makes Edge
-- Functions fail. Grant them explicitly here.
grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
