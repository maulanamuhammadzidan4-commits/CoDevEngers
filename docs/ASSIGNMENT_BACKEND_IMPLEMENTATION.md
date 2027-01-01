# Assignment backend implementation

Contract: [Assignment-API-Contract-v1.md](Assignment-API-Contract-v1.md). **Status: M2-M4 plus hardening prepared, not deployed.**
Tested on local PostgreSQL 16 and 17 with stand-in `auth` and `storage` schemas, not on Supabase or its Storage API.

## Migrations
| File (`20270101…`) | Content |
|---|---|
| `100000_assignment_lifecycle_columns` | `status`, `archived_at`, `retain_files`, validation, client privileges |
| `100100_assignment_progress` | table, RLS, progress RPCs |
| `100200_assignment_labels` | table, RLS, public label limit |
| `110000_assignment_authorization_hardening` | class-scoped admin and walkel policies, archived immutability, class-link guards |
| `110100_archive_assignment_rpc` | `archive_assignment` |
| `110200_assignment_photo_storage` | bucket settings, Storage policies and upload guard |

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
| `archive_assignment(p_assignment_id uuid)` | admin, own class | `assignment_id, status, archived_at, incomplete_count` |

`students[]`: `student_id, full_name, student_number, status, completed_at, updated_at`.

## Errors
The RPC or trigger error `message` is one of `UNAUTHENTICATED`, `FORBIDDEN`, `ASSIGNMENT_NOT_FOUND`, `ASSIGNMENT_ARCHIVED`, `VALIDATION_ERROR`, `PUBLIC_LABEL_LIMIT_REACHED`, `ASSIGNMENT_NOT_ARCHIVABLE`.
Storage upload rejections reach clients wrapped by the Storage API; map them to `STORAGE_OPERATION_FAILED` until the hosted response shape is verified.
Clients must also map: `42501` (privilege or RLS) to `FORBIDDEN`, `23514` (check) and `22P02` (bad value) to `VALIDATION_ERROR`. Anonymous calls are rejected with `42501`; map to `UNAUTHENTICATED` when there is no session.

## Behaviour to know
- Assignment, progress, label and photo access is limited to the caller's class.
- Signed-in users can no longer change `profiles.class_id`.
- Archived assignments accept no edits (only `retain_files` may change, by a trusted path) and no photo upload, overwrite or move. Admins of the class may still delete photos.
- `archive_assignment` is idempotent. A class with fewer than 10 students is always eligible.
- A profile or assignment with progress or labels cannot be deleted (`ON DELETE RESTRICT`).
- Labels on archived assignments can still be changed; the contract does not restrict this.

## Test
`backend/supabase/tests/run_local.sh` against a local PostgreSQL only.

## Not yet done
`assignment_files`, retention RPC, scheduled archive, deletion worker, scheduler, integration examples.

## Deviation from the contract
The contract (sections 2, 8) and both integration guides say there is no manual archive. `archive_assignment` was added on the project manager's instruction (2027-01-01). The documents still need to be updated.

## Check at deployment
- The migration role must be allowed to create policies and a trigger on `storage.objects`.
- With real sessions: upload to an active task succeeds; upload to an archived task, and a signed upload URL issued before archiving, are rejected.
