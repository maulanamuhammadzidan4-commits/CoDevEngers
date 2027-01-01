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

-- Minimal stand-in for the storage schema (metadata tables only, no Storage API).
CREATE SCHEMA storage;
CREATE TABLE storage.buckets(id text primary key, name text, public boolean,
  file_size_limit bigint, allowed_mime_types text[]);
CREATE TABLE storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text,
  name text, owner uuid, version text, metadata jsonb, last_accessed_at timestamptz,
  unique(bucket_id,name));
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA storage TO anon, authenticated, service_role;
GRANT ALL ON storage.objects, storage.buckets TO anon, authenticated, service_role;
-- State seen in production before these migrations.
INSERT INTO storage.buckets VALUES ('assignment-photos','assignment-photos',false,10485760,
  ARRAY['image/jpeg','image/png','image/webp','image/*']);
