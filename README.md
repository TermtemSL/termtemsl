# TermtemSL · Thai Sign Language AI

TermtemSL recognizes Thai Sign Language gestures in short videos. Upload a clip
or record a sign to see a predicted label and confidence score. The project aims
to make communication and sign practice more accessible to Deaf and hearing users.

[Installation](#installation-guide) · [Component guides](#component-guides) · [Team guidelines](#team-development-guidelines)

## What works today

- **Translate** accepts uploaded videos and silent camera recordings of up to
  10 seconds. Live mode records for two seconds, waits for one prediction, then
  records again. Gestures during processing are missed.
- **History** lets you save a prediction from an upload or manual recording.
  Saving starts off. Live clips and mock results stay out of history.
- **Education** records self-reported practice steps. Home shows your progress.
- **Accounts** use Supabase for sign-in and password recovery. Approved admins
  can view a read-only list of account IDs and creation dates.

Each prediction covers a single clip. Continuous sentence recognition,
text-to-speech, an AI tutor and graded lessons remain planned features.

## How it works

Flutter signs users in through Supabase Auth and sends each clip to the Go API.
Go verifies the access token, calls the Python service and manages access to
PostgreSQL. Python uses OpenCV and MediaPipe to extract landmarks and a
TensorFlow/Keras LSTM to predict the sign. The model runs independently for
each clip.

## Installation guide

For a local web setup, use Docker Compose, Flutter with Dart 3.13 or newer,
Chrome and a Supabase project. Run the following steps from the repository root.

1. **Configure Go.** Copy [`.env.example`](.env.example) to `.env` if it doesn't
   exist. Set the database connection and the three Supabase Auth values in
   the [Go configuration guide](backend-go/README.md#configuration).
2. **Set up saved data.** For history, lessons and admin access, follow the
   [database guide](backend-go/database/README.md). Go checks database
   connectivity at startup. It never applies migrations automatically.
3. **Start the services.** Compose starts Go after the Python health check passes.

   ```sh
   docker compose up -d --build
   docker compose ps
   ```

   Check [Go health](http://127.0.0.1:8080/health) and
   [Python health](http://127.0.0.1:8000/health). Both should return
   `{"status":"ok"}`. The [Swagger UI](http://127.0.0.1:8080/swagger/index.html)
   lists the application endpoints.

4. **Start Flutter.** Follow the [browser setup](termtem_signlanguage_ai/README.md#local-browser-setup)
   to configure the same Supabase project and run the app on port 3000.
   Sign in and try a short clip in **Translate**.

To stop both services from the repository root, run `docker compose down`.
Keep `.env` and `termtem_signlanguage_ai/config/dev.json` local.

## Component guides

| Guide | What it covers |
| --- | --- |
| [Flutter app](termtem_signlanguage_ai/README.md) | Browser and mobile setup, password reset, Google sign-in and camera checks |
| [Go API](backend-go/README.md) | Configuration, authenticated requests, error responses and Swagger |
| [Python inference](backend/README.md) | Model and mock modes, video limits and inference tests |
| [PostgreSQL](backend-go/database/README.md) | Migrations, database roles, permissions and isolation tests |

---

# Team Development Guidelines

## 1. Main Branch Protection

❌ Direct commits or pushes to the `main` branch are strictly prohibited under all circumstances.

All changes must go through:
1. Feature branch
2. Pull Request
3. Code Review
4. Approval before merge

---

## 2. Branch Naming Convention

Every branch must follow this structure:

```bash
<main-category>/<sub-problem>
```

### Examples

```bash
backend/user_api
frontend/login_page
database/auth_schema
security/jwt_fix
test/model_validation
ai/training_pipeline
docs/readme_update
```

### Allowed Main Categories

- frontend
- backend
- database
- security
- test
- ai
- docs
- devops
- refactor
- fix
- feature

---

## 3. Pull Request Review Rules

Every Pull Request MUST:
- Be reviewed by at least 1 team member
- Receive approval before merging
- Include comments if issues are found

### Review Process

#### If everything is correct:

```text
Everything looks good and ready to merge.
```

#### If issues are found:

Reviewer must provide bullet-point feedback:

```text
- Found bug in authentication middleware
- API response format is inconsistent
- Missing validation for empty inputs
```

The PR creator must:
- Fix all issues
- Reply with update notes about what was fixed

Example:

```text
Fixed:
- Added input validation
- Refactored API response structure
- Fixed middleware authorization bug
```

This process repeats until approval is granted.

---

## 4. Pull Request Template

Every Pull Request MUST follow this format:

```md
## Description
Short description about the pull request


## Relates to issue
#issue_number


## Changes

### Subproblem 1
-
-
-

### Subproblem 2
-
-
-


## Screenshots


## Checklist
- [ ] Code runs successfully
- [ ] No merge conflicts
- [ ] Reviewed locally
- [ ] Documentation updated
- [ ] Naming conventions followed
- [ ] No sensitive data exposed
```

---

## 5. Commit Message Convention

Every commit message MUST follow this format:

```bash
<type>: <short description>
```

### Examples

```bash
feat: add user authentication api
fix: resolve jwt expiration bug
chore: update dependencies
refactor: simplify database queries
docs: update installation guide
test: add model unit tests
```

### Allowed Commit Types

- feat
- fix
- chore
- docs
- refactor
- test
- style
- perf
- build

---

# Coding Standards

## General Rules

- Write clean and readable code
- Prioritize maintainability over cleverness
- Avoid unnecessary complexity
- Keep functions small and focused
- Use meaningful variable and function names
- Avoid duplicated logic
- Remove unused imports and dead code
- Avoid hardcoded values whenever possible
- Use environment variables for configurations
- Prefer reusable components and functions
- Keep business logic separated from UI logic

---

## Naming Conventions

### Variables

Use `camelCase`

```ts
userProfile
signPrediction
modelOutput
```

### Functions

Use `camelCase`

```ts
predictGesture()
fetchUserData()
trainModel()
```

### Classes

Use `PascalCase`

```ts
GestureRecognizer
UserService
PredictionEngine
```

### Constants

Use `UPPER_SNAKE_CASE`

```ts
MAX_UPLOAD_SIZE
DEFAULT_TIMEOUT
MODEL_PATH
```

### File Naming

#### Frontend Components

Use `PascalCase`

```bash
Navbar.tsx
CameraPreview.tsx
```

#### Utility Files

Use `camelCase`

```bash
apiClient.ts
modelHelper.ts
```

#### Python Files

Use `snake_case`

```bash
train_model.py
dataset_loader.py
```

---

# Formatting Standards

## Indentation

- Use 2 spaces for frontend files
- Use 4 spaces for Python files
- Never mix tabs and spaces

---

## Line Length

Recommended maximum:

```text
100 characters per line
```

---

## Comments

Write comments only when necessary.

Good:

```python
# Normalize image before inference
```

Bad:

```python
# Increment i by 1
i += 1
```

---

# Frontend Standards

- Keep components small and reusable
- Separate UI components from business/data logic
- Store shared constants in dedicated files
- Avoid deeply nested component structures
- Prefer functional components over class components
- Use TypeScript types/interfaces whenever possible
- Validate all API responses before rendering

---

# Backend Standards

- Use modular architecture
- Separate routes, services, models, and utilities
- Validate request bodies before processing
- Avoid writing business logic directly inside route handlers
- Use proper HTTP status codes
- Return consistent API response structures
- Add error handling for all endpoints

---

# AI / Model Standards

- Never overwrite trained models without backup
- Store experiment results properly
- Track model accuracy and training metrics
- Keep datasets versioned when possible
- Separate training scripts from inference scripts
- Document preprocessing steps clearly
- Save hyperparameters for reproducibility

---

# API Standards

## Success Response

```json
{
  "success": true,
  "data": {},
  "message": "Request successful"
}
```

## Error Response

```json
{
  "success": false,
  "error": "Invalid input"
}
```

---

# Security Guidelines

- Never commit `.env` files
- Never expose API keys
- Use environment variables for secrets
- Validate all user inputs
- Sanitize uploaded files
- Use HTTPS in production
- Implement authentication properly
- Avoid storing sensitive data in frontend code
- Use parameterized queries for database operations
- Review dependencies regularly for vulnerabilities

---

# Testing Guidelines

- Test features locally before creating Pull Requests
- Write unit tests for important business logic
- Verify API endpoints before merging
- Check for console errors before deployment
- Ensure responsive layouts work correctly
- Avoid merging untested code

---

# Recommended .gitignore

```gitignore
node_modules/
.env
.env.local
venv/
__pycache__/
*.pt
*.pth
dist/
build/
.next/
coverage/
.DS_Store
```

---

# Future Improvements

- Real-time sign sentence recognition
- Transformer-based gesture models
- Mobile application support
- Unreal Engine sign animation generation
- AI-powered sign language tutor
- Multi-language support

---

# Contributors

- Sorasit Kateratorn
- Napatr Saengthongsakullert

---

# License

This project is intended for educational and research purposes.
