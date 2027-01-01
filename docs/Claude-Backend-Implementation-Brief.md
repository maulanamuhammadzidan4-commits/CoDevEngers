# Claude — Backend Implementation Brief
## CoDevEngers Assignment History MVP · Contract v1

You are implementing the backend for the CoDevEngers assignment-history MVP. Follow `Assignment-API-Contract-v1.md` as the source of truth. Do not independently redesign the product contract.

## 1. Repository and environment

Repository: `https://github.com/maulanamuhammadzidan4-commits/CoDevEngers.git`  
Local backend directory: `/data/Projects/CoDevEngers/backend`

Existing stack:
- Supabase PostgreSQL, Auth, Storage, RLS.
- Website: HTML/CSS/Vanilla JS.
- Android: Kotlin + Jetpack Compose.
- Supabase JS Client is already installed in backend.
- Existing Supabase project is production-linked. Migrations must be reviewed before push.

Do not print, request, commit, or expose `.env`, anon keys, database passwords, access tokens, or service-role keys. Never place service-role credentials in client code.

## 2. Existing state to preserve

Before editing:
1. Inspect the full repository, all current migrations, package scripts, schema docs, and current Git status.
2. Inspect existing `assignments`, `classes`, `subjects`, `profiles`, enums, helper functions, grants, triggers, and RLS policies.
3. Inspect the existing Storage bucket and policies:
   - Bucket: `assignment-photos`
   - Private
   - 10 MB maximum
   - Allowed MIME types: JPEG, PNG, WebP
   - Object path: `{class_id}/{assignment_id}/{file_uuid}.{ext}`
   - Admin has `FOR ALL` policy using `public.is_admin()`.
   - Student and WalKel have class-scoped SELECT policy using the first object path segment, `public.current_user_class_id()`, and `public.current_app_role()`.
4. Do not recreate existing Storage policies blindly.
5. Preserve legacy `assignments.attachment_path` until compatibility and data impact are understood.
6. Existing roles are `admin`, `student`, `walkel`, `guest`; guest is not a normal authenticated profile account.
7. Existing helpers include `current_app_role()`, `is_admin()`, `is_walkel()`, and `current_user_class_id()`.

The Storage policy creation and a limited role test have been completed. Do not claim broader security coverage than tested.

## 3. Implement in phases

### Phase A — Schema and migrations

Implement the schema in `Assignment-API-Contract-v1.md`:
- `assignments.status`, `assignments.archived_at`, `assignments.retain_files`.
- `assignment_files`.
- `assignment_progress`.
- `assignment_labels`.
- Required indexes, constraints, triggers, updated-at behavior, grants, and RLS.

Migration requirements:
- Use new timestamped migration files; never edit an already-applied migration.
- Keep migrations reversible where practical and safe.
- Use `IF NOT EXISTS` only when it does not conceal schema drift.
- Do not assume production schema equals local schema; compare before migration.
- Preserve current rows and relationships.
- Ensure progress and file metadata foreign-key delete behavior does not accidentally destroy retained metadata.
- Add comments for non-obvious constraints and lifecycle fields.

### Phase B — RLS and database functions

Implement and test:
- Admin full operational access.
- Student class-scoped assignment reads; own progress writes; own label CRUD.
- Admin may read/update all class progress and manage all labels.
- WalKel read-only assignment and progress access; **no access at all** to `assignment_labels`.
- Student reads public labels in own class and private labels owned by self.
- Admin reads all labels, including private labels.
- No guest/anon access.

Use safe `SECURITY DEFINER` functions only when required. Fix `search_path`, schema-qualify objects, validate caller identity and role, and grant EXECUTE narrowly.

Create an atomic progress RPC:
`set_assignment_progress(p_assignment_id uuid, p_status text)`.

The function must derive `student_id` from `auth.uid()` for student calls, enforce class scope, and set/clear `completed_at` and `updated_at` server-side. Add a separately authorized admin path/function if needed; do not let a student pass another student's ID.

Enforce the five-public-label-per-assignment cap transactionally. A count-only trigger without serialization is unacceptable. Ensure concurrent inserts and private-to-public updates cannot exceed the cap. Return/map a stable `PUBLIC_LABEL_LIMIT_REACHED` error.

### Phase C — File metadata and upload lifecycle

Implement the metadata workflow:
- Only admin uploads assignment photos in MVP.
- Verify assignment/class relation and allowed MIME/size.
- Client uploads to private Storage first, then inserts `assignment_files`.
- Document compensating cleanup if metadata insert fails.
- Student and WalKel can read class files only.
- Only admin and trusted worker can delete objects.
- Preserve metadata rows after object deletion.

Do not make the bucket public. Do not store permanent signed URLs in the database.

### Phase D — Automatic archive and retention worker

Automatic archive is the agreed policy. No manual archive button/API in v1.

For each active assignment, count all student profiles in its class. A student is incomplete when no progress row exists or progress is not `completed`.

- 0–9 incomplete: archive eligible.
- 10+ incomplete: do not archive, regardless of age.
- Missing progress row counts as incomplete.
- Recommended scheduler cadence: hourly.
- Archive must be idempotent and concurrency-safe.
- Set `archived_at` once using server time.
- Schedule each active file for `archived_at + 30 days`.

`retain_files = true` suspends file deletion but does not block archiving. When protection is released, keep the original deadline; if it has already passed, the next worker run may delete the file. Do not restart the 30-day period.

Implement a trusted scheduled deletion worker:
- Claim work safely.
- Respect `retain_files`.
- Delete Storage objects idempotently.
- Set `deleted` and `deleted_at` on success.
- Set `deletion_failed` and a sanitized error on failure.
- Retry failures on subsequent runs, preferably with bounded backoff.
- Never delete `assignment_files` metadata.

Use a trusted Edge Function or scheduler architecture supported by the project. Do not invent unavailable Supabase features; document the actual scheduling mechanism and prerequisites. Secrets stay server-side.

### Phase E — Client-facing contract and docs

Produce:
- `docs/ASSIGNMENT_API_CONTRACT_V1.md` (copy the approved contract without changing behavior).
- `docs/ASSIGNMENT_BACKEND_IMPLEMENTATION.md` (schema, RPCs, RLS, worker schedule, deployment).
- `docs/ASSIGNMENT_INTEGRATION_EXAMPLES.md` (representative JS and Kotlin calls or pseudocode).
- Error mapping table shared with both clients.

Document exact table names, RPC names, argument names, return shapes, filters, sorting, pagination, and error behavior. Do not leave client developers guessing.

## 4. Testing requirements

Add repeatable tests or scripts for:
- Admin, Student, WalKel, and unauthenticated/guest access.
- Cross-class denial.
- Student cannot upload/update/delete assignment photos.
- Student cannot update another student's progress.
- Admin can correct student progress.
- WalKel can read progress but cannot mutate it.
- WalKel cannot query public or private labels.
- Student cannot read another student's private labels.
- Student can read public labels in own class.
- Public label cap under concurrent insert and visibility-change attempts.
- File path class scoping.
- Archive at 9 incomplete; no archive at 10 incomplete.
- Missing progress row counted as incomplete.
- Repeated archive runs do not reset `archived_at`.
- Retain protection before and after deadline.
- Successful deletion, failed deletion, retry, and idempotent rerun.
- Metadata remains after Storage deletion.

Use authenticated user sessions and anon key for RLS tests. Service role bypasses RLS and is not valid evidence of client authorization.

## 5. Deliverables and handoff

At completion, report:
1. Files changed and migrations added.
2. Schema diff and compatibility decisions.
3. Exact RPC signatures and response types.
4. Exact Edge Function names, invocation payloads, and schedule.
5. RLS matrix and test output by role.
6. Required environment secrets by name only (never values).
7. Commands to test locally and deploy.
8. Any unresolved issue or contract deviation.

Do not push migrations to production or alter production data without explicit approval from Zidan. Do not modify Website or Android feature UI; those are owned by Fazril and Nadzila.

## 6. Definition of done

Backend is ready for parallel integration only when:
- Contract is implemented without undocumented deviations.
- Migration and RLS tests pass.
- RPC and Edge Function signatures are documented.
- Test data and cleanup are safe.
- Both client teams can implement without waiting for additional backend design decisions.

If an existing schema detail conflicts with the contract, stop and report the conflict with evidence. Do not silently change the contract.
