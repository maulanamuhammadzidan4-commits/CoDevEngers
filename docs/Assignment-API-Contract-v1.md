# CoDevEngers — Assignment API Contract v1

**Status:** Frozen for parallel implementation  
**Scope:** Assignment history MVP for Website and Android  
**Backend:** Supabase Auth, PostgreSQL/PostgREST, Supabase Storage, PostgreSQL RPC, Supabase Edge Functions

## 1. Purpose and contract rules

This document is the shared contract for Zidan (backend), Fazril (Website), and Nadzila (Android). The logical data model, permissions, lifecycle rules, payloads, and client-visible behavior in this document are normative.

The physical database may retain compatible legacy columns. Before creating migrations, backend implementation must inspect the actual production schema and existing migrations. Do not drop or rename legacy columns without a reviewed migration and data-impact assessment.

### Architecture

- Website and Android use their respective Supabase Client SDKs.
- Normal authenticated reads and writes use Supabase Data API with PostgreSQL RLS.
- Transactional business operations use PostgreSQL RPC.
- Scheduled/trusted operations use Edge Functions or a trusted scheduled backend process.
- Never expose a `service_role` key in either client.
- No separate Express REST server is required for this MVP.

### Naming and representation

- PostgreSQL identifiers: `snake_case`.
- JSON keys: `snake_case`.
- IDs: UUID strings.
- Timestamps: ISO 8601 UTC strings.
- Missing optional values: `null`, not empty strings.
- File sizes: bytes.
- Default list page size: 20; maximum: 100.
- Stable list ordering: `assigned_at DESC, id DESC`.
- Pagination: `limit` + `offset`, with exact total count where requested.
- Search: case-insensitive title search.
- All clients must treat RLS as the final authorization boundary.

## 2. Roles and access matrix

| Resource / action | Admin | Student | WalKel | Guest / anon |
|---|---|---|---|---|
| Read class assignments | Yes | Yes, own class | Yes, own class | No |
| Create/update assignment | Yes | No | No | No |
| Archive assignment manually | No client action; system-controlled | No | No | No |
| Read assignment files | Yes | Yes, own class | Yes, own class | No |
| Upload/update/delete assignment files | Yes | No | No | No |
| Read own progress | Yes | Yes | No student self-context | No |
| Read all class progress | Yes | No | Yes, own class | No |
| Update progress | Any student in class | Own row only | No | No |
| Read public labels | Yes | Yes, own class | **No access to labels** | No |
| Read private labels | Yes | Creator only | **No access to labels** | No |
| Create labels | Yes | Yes | No | No |
| Update/delete labels | Any label | Own labels only | No | No |

Admin has full operational access, including private labels and all student progress. WalKel must not be granted SELECT or any other privilege on `assignment_labels`, even for public labels.

## 3. Data model

### 3.1 `assignments`

Existing columns include `id`, `class_id`, `subject_id`, `title`, `description`, `assigned_at`, `due_at`, `attachment_path`, `created_by`, `created_at`, and `updated_at`.

Add or confirm:

| Column | Type | Rules |
|---|---|---|
| `status` | text or enum | `active` / `archived`; default `active` |
| `archived_at` | `timestamptz` | Nullable; set by archive process |
| `retain_files` | boolean | Default `false`; admin-controlled protection for task photos |

Keep legacy `attachment_path` for compatibility until the repository and production data have been audited. New multi-file behavior uses `assignment_files`.

`due_at` remains nullable. Preserve the existing constraint that a non-null deadline cannot precede `assigned_at`.

### 3.2 `assignment_files`

| Column | Type | Rules |
|---|---|---|
| `id` | UUID PK | `gen_random_uuid()` |
| `assignment_id` | UUID FK | References `assignments` |
| `storage_path` | text | Unique object path in `assignment-photos` |
| `file_name` | text | Original/display filename |
| `mime_type` | text | JPEG, PNG, or WebP only |
| `file_size` | bigint | Greater than 0; at most 10 MB |
| `uploaded_by` | UUID FK | Admin profile that uploaded it |
| `created_at` | timestamptz | Server-generated |
| `deletion_status` | text/enum | `active`, `pending_deletion`, `deleted`, `deletion_failed` |
| `deletion_scheduled_at` | timestamptz | Nullable |
| `deleted_at` | timestamptz | Nullable |
| `deletion_error` | text | Nullable; sanitized diagnostic |

The Storage bucket is private and named `assignment-photos`. Object path format:

```text
{class_id}/{assignment_id}/{file_uuid}.{ext}
```

The first path segment must be the class UUID because the current Storage SELECT policy uses it to scope student and WalKel reads.

### 3.3 `assignment_progress`

| Column | Type | Rules |
|---|---|---|
| `id` | UUID PK | `gen_random_uuid()` |
| `assignment_id` | UUID FK | References `assignments` |
| `student_id` | UUID FK | References `profiles` |
| `status` | text/enum | `not_started`, `in_progress`, `completed` |
| `completed_at` | timestamptz | Server-managed |
| `updated_at` | timestamptz | Server-managed |

Unique constraint: `(assignment_id, student_id)`.

Progress rows are **lazy-created**: no row means `not_started`. A row is created on the student's first progress update. A transition to `completed` sets `completed_at` on the server; a transition away from `completed` clears it. Clients must not supply or override `completed_at`.

Overdue is derived, not persisted: an active assignment is overdue for a student when `due_at < now()` and that student's progress is not `completed`.

### 3.4 `assignment_labels`

| Column | Type | Rules |
|---|---|---|
| `id` | UUID PK | `gen_random_uuid()` |
| `assignment_id` | UUID FK | References `assignments` |
| `student_id` | UUID FK | Creator/owner profile |
| `name` | text | Trimmed, non-empty; enforce a documented reasonable maximum (e.g. 50 chars) |
| `visibility` | text/enum | `public`, `private` |
| `created_at` | timestamptz | Server-generated |
| `updated_at` | timestamptz | Server-generated |

Public label limit: at most **five public labels per assignment across all students**. Private labels are unlimited in the MVP.

Enforce the public limit transactionally in the database. A simple count trigger without serialization is not sufficient. Use a per-assignment row lock or transaction-scoped advisory lock in the write function/trigger. Updates from private to public must use the same limit check. A failed insert/update returns a stable application error code `PUBLIC_LABEL_LIMIT_REACHED`.

Student can update/delete only labels they own. Admin can manage all labels. WalKel cannot access the table at all.

## 4. Assignment operations

Normal table reads/writes use Supabase Data API and RLS. Do not invent a separate REST endpoint layer.

### 4.1 List assignments

Query `assignments` filtered to the authenticated user's class. Client-supported filters:

- `status` (default `active`)
- `subject_id`
- `search` (case-insensitive title)
- `due_before` / `due_after`
- `label_id` (resolved through visible labels)
- `limit` and `offset`

Order by `assigned_at DESC, id DESC`.

Use a single page query for assignments and bounded follow-up queries for related data (files, current user's progress, visible labels). Do not perform one query per assignment (avoid N+1).

For each assignment, client view model exposes:

```json
{
  "id": "uuid",
  "class_id": "uuid",
  "subject_id": "uuid",
  "title": "Membuat aplikasi CRUD",
  "description": "Buat aplikasi sederhana.",
  "assigned_at": "2027-01-01T08:00:00Z",
  "due_at": "2027-01-05T15:00:00Z",
  "status": "active",
  "archived_at": null,
  "subject": {
    "id": "uuid",
    "name": "Pemrograman Web"
  },
  "files": [],
  "my_progress": {
    "status": "in_progress",
    "completed_at": null,
    "updated_at": "2027-01-01T10:00:00Z"
  }
}
```

`subject`, `files`, and `my_progress` are client view-model fields assembled from the existing subject relation, `assignment_files`, and the current user's `assignment_progress`. If no progress row exists, return a synthesized `not_started` state in the client model; do not persist a row merely because a list was opened.

### 4.2 Create/update assignment

Admin-only. Required create fields: `class_id`, `title`; optional: `subject_id`, `description`, `assigned_at`, `due_at`. The server supplies IDs, `created_by`, timestamps, and default status. Validate class scope and deadline.

Do not allow clients to set `archived_at`, deletion fields, or internal lifecycle flags through ordinary assignment writes.

### 4.3 Delete assignment

Hard deletion is **not part of the MVP client contract**. Use archive lifecycle instead. Do not cascade-delete file metadata as part of photo cleanup. Any future assignment deletion feature requires a separate retention and data-integrity decision.

## 5. Progress operations

### 5.1 Student updates own progress

Use a database RPC to provide atomic upsert and server-managed timestamps:

```text
set_assignment_progress(p_assignment_id uuid, p_status text)
```

Allowed status values: `not_started`, `in_progress`, `completed`.

- Student may update only their own progress.
- Admin may update progress for students in their class through an admin-authorized operation.
- WalKel is read-only.
- `completed_at` is set/cleared by the database.
- Reject progress changes for archived assignments unless a separately approved policy is introduced.

Example input:

```json
{
  "p_assignment_id": "uuid",
  "p_status": "completed"
}
```

Example result:

```json
{
  "assignment_id": "uuid",
  "student_id": "uuid",
  "status": "completed",
  "completed_at": "2027-01-01T10:30:00Z",
  "updated_at": "2027-01-01T10:30:00Z"
}
```

### 5.2 Read progress summary

Admin and WalKel can read class progress. Student can read only their own progress.

A summary for one assignment should expose total enrolled students, completed count, incomplete count, and per-student status only to Admin/WalKel. Use an RPC or bounded query with RLS; do not expose other students' individual progress to a student.

## 6. Label operations

Use Supabase Data API for ordinary CRUD with RLS, plus a transaction-safe database function/trigger to enforce the public-label cap.

- Student can create `public` or `private` labels for assignments in their class.
- Student can update/delete only labels where `student_id = auth.uid()`.
- Admin can manage every label.
- Student sees all public labels for their class plus their own private labels.
- Admin sees all labels, including private labels.
- WalKel has no access to `assignment_labels`.
- Validate trimmed label name and `visibility`.
- Public count is global per assignment, not per student.

## 7. File operations

### 7.1 Upload sequence

1. Admin selects a JPEG, PNG, or WebP file, maximum 10 MB.
2. Client obtains assignment `class_id`.
3. Client generates a UUID filename and uploads to:

   ```text
   {class_id}/{assignment_id}/{file_uuid}.{ext}
   ```

4. Client inserts metadata into `assignment_files`.
5. If metadata insert fails, client attempts to remove the just-uploaded object using the admin session. Record/log cleanup failure for reconciliation.

Do not upload student work photos in this MVP. Students and WalKel cannot upload or delete assignment photos.

### 7.2 Read/download

Authenticated class members can read files for their class. Use the private bucket's authenticated `download()` flow. Do not make the bucket public. Signed URLs may be used only if needed and must have a short expiry; never persist them as permanent metadata.

### 7.3 File deletion

Only the trusted lifecycle worker deletes files automatically. Admin may manually manage files. Preserve `assignment_files` metadata after the Storage object is deleted. Update lifecycle columns after each successful/failed deletion attempt.

## 8. Automatic archive and retention

Archiving is automatic; there is no manual client archive action in v1.

### 8.1 Eligibility

For each active assignment, count students in the assignment's class (`profiles.role = student`). A student is incomplete if their progress is absent or status is not `completed`.

- 0–9 incomplete students: eligible for automatic archive.
- 10 or more incomplete students: not eligible, regardless of assignment age.
- Missing progress row counts as `not_started` and therefore incomplete.

The scheduler evaluates active assignments periodically (recommended cadence: hourly). The archive operation must be concurrency-safe and idempotent. The threshold is the eligibility rule; do not add a three-month override.

### 8.2 Retention

When an assignment is archived:

- Set `status = archived`.
- Set `archived_at` once, using server time.
- Set each active file's `deletion_scheduled_at = archived_at + interval '30 days'`.
- Do not delete assignment metadata or `assignment_files` metadata.

`retain_files = true` suspends photo deletion but does not prevent assignment archiving. When retention is released:
- If the 30-day deadline has not passed, retain the original scheduled deadline.
- If the deadline has passed, the file becomes eligible for the next deletion worker run.
- Do not restart a new 30-day countdown unless a separate product decision changes this contract.

### 8.3 Deletion worker

A trusted scheduled process:
- Selects eligible files with `deletion_scheduled_at <= now()`, `deletion_status` in a retryable state, and parent assignment `retain_files = false`.
- Claims work safely to avoid two workers deleting the same object concurrently.
- Deletes Storage objects idempotently.
- Marks success as `deleted`, sets `deleted_at`, clears `deletion_error`.
- On failure, marks `deletion_failed`, stores a sanitized error, and retries on subsequent runs with bounded backoff.
- Never deletes the PostgreSQL metadata row.

The worker must use a server secret stored only in the Edge Function environment. Do not place service credentials in client code.

## 9. Retain protection

Admin-only operation. Recommended RPC:

```text
set_assignment_file_retention(p_assignment_id uuid, p_retain boolean)
```

This changes `assignments.retain_files`. It does not change archive status. It must be audited through timestamps or an audit record if the existing project audit design supports it.

## 10. Stable application error codes

Clients normalize Supabase/PostgreSQL/Edge Function errors into these codes:

| Code | Meaning |
|---|---|
| `UNAUTHENTICATED` | No valid session |
| `FORBIDDEN` | User lacks permission |
| `ASSIGNMENT_NOT_FOUND` | Assignment unavailable |
| `ASSIGNMENT_ARCHIVED` | Progress mutation disallowed for archived task |
| `ASSIGNMENT_NOT_ARCHIVABLE` | Archive eligibility not met |
| `PUBLIC_LABEL_LIMIT_REACHED` | Five public labels already exist |
| `INVALID_FILE_TYPE` | Unsupported MIME type |
| `FILE_TOO_LARGE` | File exceeds 10 MB |
| `FILE_NOT_FOUND` | File/object unavailable |
| `STORAGE_OPERATION_FAILED` | Storage operation failed |
| `VALIDATION_ERROR` | Invalid field or payload |
| `INTERNAL_ERROR` | Unexpected server error |

For Edge Functions, use a consistent JSON envelope:

```json
{
  "error": {
    "code": "ASSIGNMENT_NOT_ARCHIVABLE",
    "message": "The assignment still has 10 or more incomplete students."
  }
}
```

Direct PostgREST/RPC errors may use PostgreSQL error codes/messages; each client must normalize known constraint/function errors into the application codes above. Never display raw database internals to end users.

## 11. Security and implementation requirements

- RLS is mandatory on all new tables.
- Verify `GRANT` privileges as well as RLS policies.
- Use `SECURITY DEFINER` only when necessary; set a fixed safe `search_path`, schema-qualify objects, and explicitly validate `auth.uid()` and role.
- Do not trust client-supplied `student_id`, `uploaded_by`, `created_by`, `completed_at`, `archived_at`, or deletion state.
- Ensure every foreign key and query is class-scoped.
- Do not grant WalKel access to `assignment_labels`.
- Test with real authenticated sessions and anon key, not service role for RLS tests.
- Service-role credentials may only be used by trusted server-side workers.
- Avoid N+1 queries and unbounded list results.

## 12. Acceptance criteria

The contract is implemented when:

1. Existing production schema is audited and migrations preserve existing data.
2. All four tables/structures and required constraints exist.
3. Admin, Student, and WalKel RLS behavior matches Section 2.
4. Student progress updates are atomic and timestamps are server-controlled.
5. Public label cap cannot be exceeded under concurrent requests.
6. WalKel cannot read even public labels.
7. Private labels are visible only to their owner and Admin.
8. Assignment photo upload/read works with the existing private bucket.
9. Automatic archive applies the 0–9 incomplete threshold and never archives at 10+.
10. Retention and deletion worker preserve metadata, support retry, and respect retain protection.
11. Website and Android can implement against the same payload and error contract.
12. Backend tests cover allowed and denied operations for all roles.

## 13. Explicitly out of scope

- ZIP/bulk download.
- Uploading photos of student work.
- Guest access to assignments, progress, labels, or Storage.
- Separate Express REST API.
- Hard deletion of assignments through client UI.
