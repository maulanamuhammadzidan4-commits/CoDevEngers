# CoDevEngers — Website Integration Guide v1
## Assignment History MVP · Fazril

This guide is the Website-side implementation contract. Follow `Assignment-API-Contract-v1.md`. Backend behavior must not be reimplemented with client-side assumptions.

## 1. Stack and integration

- HTML, CSS, Vanilla JavaScript.
- Use the project's existing Supabase JS Client initialization and authentication session.
- Use the existing shared Supabase client; do not create a second client per page.
- Use the anon/publishable key only. Never use `service_role`.
- Use the authenticated session for every protected request.
- Do not hardcode user IDs, class IDs, role assumptions, or production object paths.

## 2. Required screens and states

Implement:
1. Assignment list.
2. Assignment detail.
3. Admin assignment create/edit.
4. Student progress control.
5. Admin/WalKel class progress view.
6. Label list/create/edit/delete.
7. Assignment photo view and admin upload.
8. Loading, empty, error, and permission-denied states.

Role-based UI is for usability only. RLS remains the security boundary.

## 3. Shared client model

Normalize database rows into a view model:

```js
{
  id: "uuid",
  class_id: "uuid",
  subject_id: "uuid",
  title: "Membuat aplikasi CRUD",
  description: "Buat aplikasi sederhana.",
  assigned_at: "2027-01-01T08:00:00Z",
  due_at: "2027-01-05T15:00:00Z",
  status: "active",
  archived_at: null,
  subject: { id: "uuid", name: "Pemrograman Web" },
  files: [],
  my_progress: {
    status: "not_started",
    completed_at: null,
    updated_at: null
  }
}
```

The `subject`, `files`, and `my_progress` fields may be assembled from bounded related queries. Fetch a page of assignments first, then fetch related rows using `.in()` with the page's assignment IDs. Do not issue one query per card.

## 4. Assignment list

Query `assignments` through Supabase Data API. Apply:
- Current class scope (RLS also enforces it).
- `status`, default `active`.
- Optional `subject_id`.
- Case-insensitive title search.
- Optional deadline range.
- Pagination with default 20, maximum 100.
- Stable sort `assigned_at DESC, id DESC`.

Use exact count if the UI needs page totals. Treat no progress row as `not_started`. Overdue is derived when `due_at` is before current time and progress is not completed; do not write an overdue status to the database.

For label filtering, first query labels visible to the current user, then filter assignment IDs. Do not reveal private label names or existence to another student. WalKel UI must not query labels.

## 5. Progress

Student:
- Show own progress.
- Allow `not_started`, `in_progress`, `completed`.
- Call the backend RPC `set_assignment_progress` with `p_assignment_id` and `p_status`.
- Do not send `student_id`, `completed_at`, or timestamps.
- Refresh the affected assignment progress after success.

Admin:
- Can view all students' progress.
- Can correct a student's progress only through the admin-authorized backend operation documented by Claude.
- Never call the student self-progress RPC with an arbitrary student ID.

WalKel:
- Can view all class progress.
- No mutation controls.

Archived assignments are read-only for progress in v1.

## 6. Labels

- Student can create public/private labels.
- Student can edit/delete only labels they own.
- Student sees public labels and their own private labels.
- Admin can manage and see all labels.
- WalKel must not call the label table or any label RPC.
- Public labels are limited to five per assignment across all students.
- Handle `PUBLIC_LABEL_LIMIT_REACHED` with a clear message and refresh the visible label list.
- Trim whitespace before submission; backend validates again.

Do not use a local-only label as if it were persisted. Do not silently convert private labels to public.

## 7. Photo upload and display

Bucket: `assignment-photos` (private). Allowed types: JPEG, PNG, WebP. Maximum: 10 MB.

Upload only for admins:
1. Validate type and size client-side for immediate feedback.
2. Build path `{class_id}/{assignment_id}/{file_uuid}.{ext}`.
3. Upload through `supabase.storage.from('assignment-photos').upload(path, file, options)`.
4. Insert the returned path and file metadata into `assignment_files`.
5. If metadata insertion fails, attempt admin cleanup of the uploaded object and show an error.
6. Refresh the assignment's file list.

For display/download, use the authenticated Storage `download()` method. Convert the returned Blob to an object URL for display and revoke object URLs when no longer needed. Do not persist signed URLs. Do not make the bucket public.

Student and WalKel can read class photos but cannot upload, update, or delete them.

## 8. Automatic archive behavior

There is no manual archive action in v1. The backend scheduler archives eligible assignments when fewer than 10 students are incomplete (0–9). A missing progress row counts as incomplete. If 10 or more remain incomplete, the task stays active regardless of age.

Clients display the returned `status` and `archived_at`. Do not calculate or trigger archive on the browser. Archived tasks are read-only for progress. Photo retention is 30 days from archive; admin retain protection can delay deletion.

## 9. Error handling

Normalize Supabase errors to the shared codes:
- `UNAUTHENTICATED`
- `FORBIDDEN`
- `ASSIGNMENT_NOT_FOUND`
- `ASSIGNMENT_ARCHIVED`
- `PUBLIC_LABEL_LIMIT_REACHED`
- `INVALID_FILE_TYPE`
- `FILE_TOO_LARGE`
- `FILE_NOT_FOUND`
- `STORAGE_OPERATION_FAILED`
- `VALIDATION_ERROR`
- `INTERNAL_ERROR`

Do not show raw SQL, policy names, stack traces, tokens, or secrets. For a Storage remove call, do not assume an empty error means an object was deleted; verify the resulting state if deletion outcome matters.

## 10. Security checklist

- [ ] No service-role key in HTML/JS or build assets.
- [ ] Every protected operation uses the signed-in user's Supabase session.
- [ ] UI role checks do not replace RLS.
- [ ] No cross-class data is rendered.
- [ ] WalKel makes no label queries.
- [ ] Private labels are never cached/shared across user sessions.
- [ ] Object URLs are revoked.
- [ ] No permanent signed URL is stored.
- [ ] Upload path uses the exact class/assignment/file UUID structure.
- [ ] Loading, empty, and denied states are implemented.

## 11. Handoff checklist

Before marking Website integration complete:
- Test as Admin, Student, and WalKel.
- Confirm cross-class denial.
- Confirm student progress affects only the signed-in student.
- Confirm admin progress correction works.
- Confirm WalKel can view progress but cannot mutate it.
- Confirm WalKel cannot access labels.
- Confirm private label isolation.
- Confirm public label cap error.
- Confirm file upload/download and denied upload/delete behavior.
- Confirm automatic archive is reflected without a client-side archive action.
