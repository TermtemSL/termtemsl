-- Run once as the migration owner. The Go server only needs the permissions
-- of termtem_app, never a superuser or a Supabase service key.
BEGIN;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'termtem_app') THEN
        CREATE ROLE termtem_app NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
    ELSIF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'termtem_app'
                  AND (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolcanlogin)) THEN
        RAISE EXCEPTION 'termtem_app must be a non-privileged group role';
    END IF;
END
$$;

CREATE SCHEMA IF NOT EXISTS termtem;
REVOKE ALL ON SCHEMA termtem FROM PUBLIC;
GRANT USAGE ON SCHEMA termtem TO termtem_app;

-- Only real predictions are saved, so the mode is implicit.
-- One row is one saved result. Supabase owns the account information.
-- No recording, storage path, user email or hand coordinates are copied here.
CREATE TABLE IF NOT EXISTS termtem.translation_history (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    source text NOT NULL CHECK (source IN ('upload', 'camera')),
    label text NOT NULL CHECK (char_length(btrim(label)) BETWEEN 1 AND 128),
    confidence double precision NOT NULL CHECK (confidence BETWEEN 0 AND 1),
    frame_count integer NOT NULL CHECK (frame_count > 0),
    created_at timestamptz NOT NULL DEFAULT now()
);

-- This matches the owner filter and newest-first ordering of GET /api/history.
CREATE INDEX IF NOT EXISTS translation_history_owner_latest
    ON termtem.translation_history (user_id, created_at DESC, id DESC);

ALTER TABLE termtem.translation_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE termtem.translation_history FORCE ROW LEVEL SECURITY;
REVOKE ALL ON termtem.translation_history FROM PUBLIC, termtem_app;
GRANT SELECT, INSERT, DELETE ON termtem.translation_history TO termtem_app;

-- Supabase roles may not exist on the isolated local PostgreSQL test server.
DO $$
DECLARE client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles
                       WHERE rolname IN ('anon', 'authenticated', 'service_role')
    LOOP
        EXECUTE format('REVOKE ALL ON SCHEMA termtem FROM %I', client_role);
        EXECUTE format('REVOKE ALL ON termtem.translation_history FROM %I', client_role);
    END LOOP;
END
$$;

-- Go sets the verified UUID for the current transaction only. An unset or
-- cleared setting becomes NULL, which matches no owner.
DROP POLICY IF EXISTS history_owner ON termtem.translation_history;
CREATE POLICY history_owner ON termtem.translation_history TO termtem_app
    USING (user_id = NULLIF(current_setting('termtem.user_id', true), '')::uuid)
    WITH CHECK (user_id = NULLIF(current_setting('termtem.user_id', true), '')::uuid);

COMMIT;
