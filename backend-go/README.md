# TermtemSL Go API

Flutter calls this Gin service for identity, translation, history, lessons and
admin access. Go verifies Supabase access tokens, queries PostgreSQL and sends
clips to the [Python inference service](../backend/README.md).

## Configuration

For Docker Compose, copy the root [`.env.example`](../.env.example) to `.env`
if needed. Use one Supabase project for all four required values.

| Variable | Value |
| --- | --- |
| `DATABASE_URL` | PostgreSQL connection string for the server login, with TLS |
| `SUPABASE_URL` | `https://YOUR_PROJECT_REF.supabase.co` |
| `SUPABASE_JWT_ISSUER` | `https://YOUR_PROJECT_REF.supabase.co/auth/v1` |
| `SUPABASE_JWT_AUDIENCE` | `authenticated` |

Go fetches the project's public signing keys at startup and checks ES256 tokens
locally. Supabase handles sign-in, password resets and OAuth. Keep database
credentials out of Flutter. Go needs no JWT secret, private signing key or
Supabase service-role key.

The [database guide](database/README.md) covers the two migrations and the
restricted server login. A successful `GET /health/db` confirms connectivity
only. It does not check schema versions or grants.

## Run the API

For both services in Docker, follow the [project setup](../README.md#installation-guide).
Compose sets `AI_SERVICE_URL=http://ai-python:8000` and publishes the Go API
on `127.0.0.1:8080`. Check startup with `docker compose logs --tail=30 backend-go`.

To run Go directly, install the version in [go.mod](go.mod) and set the four
required variables in your shell. The Go process does not read `.env` files.
Stop any Go container using port 8080 first. From the repository root, run

```sh
docker compose up -d --build ai-python
cd backend-go
go mod download
go run .
```

The local defaults are `BIND_ADDRESS=127.0.0.1`, `PORT=8080` and
`AI_SERVICE_URL=http://127.0.0.1:8000`. Go requires database connectivity and
the initial Supabase signing keys to start. The local Flutter web origins are
listed in [middleware/cors.go](middleware/cors.go).

## API reference

In [Swagger UI](http://127.0.0.1:8080/swagger/index.html), select **Authorize**
and enter `Bearer YOUR_SUPABASE_ACCESS_TOKEN` for a test account. Check
`GET /api/me` before and after authorization. Expect 401 first, then 200
with the account UUID. Keep access tokens out of logs and screenshots.

| Method | Path | Access | Result |
| --- | --- | --- | --- |
| GET | `/health` | Public | API liveness |
| GET | `/health/db` | Public | Database connectivity |
| POST | `/api/videos/upload` | Public | Legacy disk upload, without inference |
| GET | `/api/me` | Signed in | Verified user ID and `is_admin` when true |
| POST | `/api/videos/process` | Signed in | Prediction and history status |
| GET | `/api/history?offset=0` | Signed in | Up to 50 of your saved predictions, newest first |
| DELETE | `/api/history/{id}` | Signed in | Remove one of your predictions |
| GET | `/api/lessons` | Signed in | Shared catalog and your completed step counts |
| POST | `/api/lessons/{id}/progress` | Signed in | Advance one step if `expected_steps` matches the stored count |
| GET | `/api/admin/users?offset=0` | Admin | Up to 50 account IDs and creation dates |

**Deployment caution.** The legacy upload route stores files on disk and permits
anonymous requests. Restrict access before exposing this service publicly.
The storage limits are 256 MiB and 256 entries. Flutter uses the protected
processing route instead.

## Process a clip

Send `multipart/form-data` to `POST /api/videos/process`.

| Field | Accepted values |
| --- | --- |
| `video` | One MP4, MOV, AVI, MKV or WebM file up to 32 MiB |
| `source` | `upload` (default), `camera` or `live` |
| `save_history` | `false` (default) or `true` |

Go maps `video` to Python's `file` field and keeps the bearer token in Go.
A successful response includes `data.prediction` with a label, confidence and
mode (`model` or `mock`). The top-level `history_status` is one of the following.

- `saved` means Go saved an eligible model prediction with consent.
- `skipped` means saving was off or the prediction was live or mocked.
- `unavailable` means translation succeeded and the database write failed.

Go allows two concurrent translations per process and one per account. Each
request sent to Python produces a timing event on standard output.

| HTTP status | Meaning |
| --- | --- |
| 400 / 413 | Invalid input or upload too large |
| 401 / 403 | Missing or invalid token, or insufficient access |
| 422 | Python rejected the clip or reported a processing failure |
| 429 | Processing capacity is full. Check `Retry-After` before retrying. |
| 502 | AI service unreachable or invalid response |
| 503 | Saved data unavailable |
| 504 | Python reported a timeout or Go reached its 120-second AI deadline |

## Tests and Swagger

From `backend-go/`, run

```sh
go vet ./...
go test -race ./...
go build ./...
```

The default tests use local fixtures for Supabase token verification and the
Python API. See the [isolated PostgreSQL test](database/README.md#run-the-isolated-integration-test)
for migration and account isolation checks.

For a live inference check, set `TERMTEM_AI_TEST_URL=http://127.0.0.1:8000`
and `TERMTEM_AI_TEST_VIDEO` to the absolute path of a short test video.
Run `go test -count=1 ./routes -run TestProcessingWithLivePython -v`.
This check uses a local identity fixture and expects Python in model mode.

After editing handler annotations, regenerate [Swagger JSON](docs/swagger.json)
and [YAML](docs/swagger.yaml) from `backend-go/` with the pinned Swaggo CLI.

```sh
go run github.com/swaggo/swag/cmd/swag@v1.8.12 init -g main.go
go test ./routes -run TestSwaggerBearerSecurity
```
