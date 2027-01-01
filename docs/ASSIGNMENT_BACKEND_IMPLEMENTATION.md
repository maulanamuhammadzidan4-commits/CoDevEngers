# Assignment backend implementation

Contract: [Assignment-API-Contract-v1.md](Assignment-API-Contract-v1.md). **Status: M2-M4 prepared, not deployed.**
Tested only on local PostgreSQL 16 with a stand-in `auth` schema, not on Supabase. Not yet compared with production.

## Migrations
| File (`20270101…`) | Content |
|---|---|
| `100000_assignment_lifecycle_columns` | `status`, `archived_at`, `retain_files`, validation, client privileges |
| `100100_assignment_progress` | table, RLS, progress RPCs |
| `100200_assignment_labels` | table, RLS, public label limit |

## Client writes
- `assignments` insert: `class_id, subject_id, title, description, assigned_at, due_at, attachment_path`. Update: the same without `class_id`. Sending any other column is rejected. No delete.
- `assignment_progress`: read only; write through RPC.
- `assignment_labels` insert: `assignment_id, name, visibility` (do not send `student_id`). Update: `name, visibility`.

## RPCs
| RPC | Caller | Returns |
|---|---|---|
| `set_assignment_progress(p_assignment_id uuid, p_status text)` | student | object: `assignment_id, student_id, status, completed_at, updated_at` |
| `admin_set_assignment_progress(p_assignment_id uuid, p_student_id uuid, p_status text)` | admin, own class | same object |
| `get_assignment_progress_summary(p_assignment_id uuid)` | admin, walkel, own class | `assignment_id, total_students, completed_count, incomplete_count, students[]` |

`students[]`: `student_id, full_name, student_number, status, completed_at, updated_at`.

## Errors
The RPC or trigger error `message` is one of `UNAUTHENTICATED`, `FORBIDDEN`, `ASSIGNMENT_NOT_FOUND`, `ASSIGNMENT_ARCHIVED`, `VALIDATION_ERROR`, `PUBLIC_LABEL_LIMIT_REACHED`.
Clients must also map: `42501` (privilege or RLS) to `FORBIDDEN`, `23514` (check) and `22P02` (bad value) to `VALIDATION_ERROR`. Anonymous calls are rejected with `42501`; map to `UNAUTHENTICATED` when there is no session.

## Behaviour to know
- Admin progress and label access is limited to the admin's class. The older assignment policy for admins is unchanged.
- A profile or assignment with progress or labels cannot be deleted (`ON DELETE RESTRICT`).
- Labels on archived assignments can still be changed; the contract does not restrict this.

## Test
`backend/supabase/tests/run_local.sh` against a local PostgreSQL only.

## Not yet done
Storage bucket and policies in a migration, `assignment_files`, retention RPC, archive and deletion workers, scheduler, integration examples.
