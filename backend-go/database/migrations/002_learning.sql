-- Apply after 001_translation_history.sql, using the same migration owner.
BEGIN;

CREATE TABLE IF NOT EXISTS termtem.lessons (
    id text PRIMARY KEY CHECK (id ~ '^[a-z0-9_-]{1,64}$'),
    title text NOT NULL CHECK (btrim(title) <> ''),
    category text NOT NULL CHECK (btrim(category) <> ''),
    total_steps integer NOT NULL CHECK (total_steps > 0),
    display_order integer NOT NULL UNIQUE
);

INSERT INTO termtem.lessons (id, title, category, total_steps, display_order) VALUES
    ('greetings',  'Essential Greetings', 'Basics',    5, 1),
    ('family',     'Family Members',      'Basics',    4, 2),
    ('food',       'Ordering Food',       'Food',     10, 3),
    ('directions', 'Directions',          'Travel',    8, 4),
    ('medical',    'Medical Help',        'Emergency', 5, 5)
ON CONFLICT (id) DO NOTHING;

-- The composite key means one learner has one progress row per lesson.
-- The lesson title and total are stored only once in the catalog above.
CREATE TABLE IF NOT EXISTS termtem.lesson_progress (
    user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    lesson_id text NOT NULL REFERENCES termtem.lessons(id) ON DELETE CASCADE,
    steps_done integer NOT NULL CHECK (steps_done >= 0),
    PRIMARY KEY (user_id, lesson_id)
);
CREATE INDEX IF NOT EXISTS lesson_progress_lesson ON termtem.lesson_progress (lesson_id);

-- No default admins. Only a database operator can change this allowlist.
CREATE TABLE IF NOT EXISTS termtem.admins (
    user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE
);

REVOKE ALL ON termtem.lessons, termtem.lesson_progress, termtem.admins FROM PUBLIC, termtem_app;
GRANT SELECT ON termtem.lessons TO termtem_app;
GRANT SELECT, INSERT, UPDATE (steps_done) ON termtem.lesson_progress TO termtem_app;

ALTER TABLE termtem.lessons ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS read_catalog ON termtem.lessons;
CREATE POLICY read_catalog ON termtem.lessons FOR SELECT TO termtem_app USING (true);

ALTER TABLE termtem.lesson_progress ENABLE ROW LEVEL SECURITY;
ALTER TABLE termtem.lesson_progress FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS progress_owner ON termtem.lesson_progress;
CREATE POLICY progress_owner ON termtem.lesson_progress TO termtem_app
    USING (user_id = NULLIF(current_setting('termtem.user_id', true), '')::uuid)
    WITH CHECK (user_id = NULLIF(current_setting('termtem.user_id', true), '')::uuid);

-- PostgreSQL CHECKs cannot look up another table. Verify the catalog limit
-- here too so a direct write cannot record an impossible completion count.
CREATE OR REPLACE FUNCTION termtem.check_progress() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NEW.steps_done > (SELECT total_steps FROM termtem.lessons WHERE id = NEW.lesson_id) THEN
        RAISE EXCEPTION 'progress exceeds lesson length' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END
$$;
DROP TRIGGER IF EXISTS check_progress ON termtem.lesson_progress;
CREATE TRIGGER check_progress BEFORE INSERT OR UPDATE ON termtem.lesson_progress
    FOR EACH ROW EXECUTE FUNCTION termtem.check_progress();

-- The migration owner can read the allowlist. Go receives only the answer for
-- its verified caller, never access to the allowlist or the auth.users table.
ALTER TABLE termtem.admins ENABLE ROW LEVEL SECURITY;
CREATE OR REPLACE FUNCTION termtem.is_admin() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT 1 FROM termtem.admins AS a
        WHERE a.user_id = NULLIF(current_setting('termtem.user_id', true), '')::uuid
    )
$$;

CREATE OR REPLACE FUNCTION termtem.list_users(page_offset integer)
RETURNS TABLE (id uuid, created_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    -- Recheck on every page even if Go has already checked the admin badge.
    IF NOT termtem.is_admin() THEN
        RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
    END IF;
    IF page_offset IS NULL OR page_offset NOT BETWEEN 0 AND 100000 THEN
        RAISE EXCEPTION 'invalid offset' USING ERRCODE = '22023';
    END IF;
    RETURN QUERY SELECT u.id, u.created_at FROM auth.users AS u
        ORDER BY u.created_at DESC, u.id DESC LIMIT 50 OFFSET page_offset;
END
$$;

REVOKE ALL ON FUNCTION termtem.check_progress(), termtem.is_admin(),
    termtem.list_users(integer) FROM PUBLIC, termtem_app;
GRANT EXECUTE ON FUNCTION termtem.is_admin(), termtem.list_users(integer) TO termtem_app;

DO $$
DECLARE client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles
                       WHERE rolname IN ('anon', 'authenticated', 'service_role')
    LOOP
        EXECUTE format('REVOKE ALL ON termtem.lessons, termtem.lesson_progress, termtem.admins FROM %I', client_role);
        EXECUTE format('REVOKE ALL ON FUNCTION termtem.check_progress(), termtem.is_admin(), termtem.list_users(integer) FROM %I', client_role);
    END LOOP;
END
$$;

COMMIT;
