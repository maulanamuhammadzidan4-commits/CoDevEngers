-- Plain PostgreSQL stand-in for Supabase. Local throwaway databases ONLY.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN
    CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role BYPASSRLS;
  END IF;
END $$;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid primary key, email text, encrypted_password text);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$ select nullif(current_setting('test.uid',true),'')::uuid $$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql AS $$ select '{"role":"authenticated"}'::jsonb $$;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;
-- Permissive defaults, so the explicit REVOKEs are really exercised.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON FUNCTIONS TO anon, authenticated, service_role;
