# TermtemSL PostgreSQL setup

The [Go API](../README.md) uses the private `termtem` schema for translation
history, practice progress and admin access. Supabase manages `auth.users`.
Run the migrations separately from application startup.

## What each row means

| Table | Key | Contents |
| --- | --- | --- |
| `auth.users` | `id` | Supabase owns identity and account creation dates. |
| `termtem.translation_history` | `id` | One saved prediction, its owner and the time Go saved it. |
| `termtem.lessons` | `id` | One lesson's title, category, length and order. |
| `termtem.lesson_progress` | `(user_id, lesson_id)` | One learner's completed step count for one lesson. |
| `termtem.admins` | `user_id` | Permission to list account IDs and creation dates. Initially empty. |

The user and lesson IDs are foreign keys. This avoids copying account details
and lesson titles into every activity record. The step count depends on both
keys. The UI can calculate a percentage from the current lesson length. A
missing progress row means zero completed steps. The recorded count measures
self-reported practice, not a graded assessment.

History is opt-in. Only real model results from uploads and camera recordings
are eligible. These tables never store clips, filenames, coordinates or live
windows. The history query returns up to 50 rows per page, newest first.
Older rows remain stored until deletion. Mode is always model, so the Go service
derives it when reading history. Users can delete individual entries. Removing
an account from `auth.users` also deletes its history, progress and admin flag.

## Run the isolated integration test

From `backend-go`, use a disposable local PostgreSQL cluster containing a
database named `termtem_test`. Use a local administrative login with permission
to create databases and roles. Replace the placeholders before running.

```sh
TERMTEM_TEST_DATABASE_URL='postgres://USER:PASSWORD@127.0.0.1:PORT/termtem_test?sslmode=disable' \
  go test -count=1 -run TestPostgres -v ./database
```

The test ignores `DATABASE_URL` and skips when its own URL is missing. It
creates a temporary database with a minimal `auth.users` fixture, runs both
migrations twice, then drops just that temporary database. The group role
`termtem_app` is shared across the local cluster and remains after the test.
Use the local server only. A successful test does not apply changes to Supabase.

## Deploy after reviewing the migrations

1. In a staging project first, connect as a migration owner that can create
   roles and schemas, reference `auth.users(id)` and read `id` and `created_at`.
   Run [001](migrations/001_translation_history.sql), then
   [002](migrations/002_learning.sql) as the same owner. The Go server never
   applies migrations on startup. Keep `termtem` outside the exposed Data API
   schemas.
2. Create a **separate server login** once. In an interactive `psql` session,
   use the password prompt so the secret is absent from the SQL file.

   ```sql
   CREATE ROLE termtem_server LOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
   GRANT termtem_app TO termtem_server;
   \password termtem_server
   ```

3. Set the backend's private `DATABASE_URL` to a connection using that login
   and the project's TLS settings. Restart Go. Keep the privileged migration
   login out of the running service. As the server login, verify the following
   returns `termtem_app`, `5` and `0` in a newly initialized project. No user
   is selected in this check.

   ```sql
   BEGIN;
   SET LOCAL ROLE termtem_app;
   SELECT current_user;
   SELECT count(*) FROM termtem.lessons;
   SELECT count(*) FROM termtem.translation_history;
   ROLLBACK;
   ```

4. If an administrator has been approved, the migration owner can add that
   existing account's UUID to `termtem.admins(user_id)`. Remove its row to
   revoke access. The application cannot modify this list.

Each repository transaction uses [SET LOCAL ROLE](https://www.postgresql.org/docs/current/sql-set-role.html)
to take only `termtem_app` privileges. It fails if the login cannot select the
role. For private data, Go sets `termtem.user_id` from the verified token on
that transaction and filters by owner in SQL. PostgreSQL
[row security policies](https://www.postgresql.org/docs/current/ddl-rowsecurity.html)
check the ID again. Both settings end at commit or rollback before the pool
reuses the connection.

The server credential is trusted to assert a user ID. Anyone who can execute
arbitrary SQL as the server could change that ID. Keep credentials private and
preserve parameterized queries. The two restricted admin functions run with
their owner's permissions and check the current user against the allowlist.
The server has no direct read access to the underlying account table.
