# CoDevEngers — Android Integration Guide v1
## Assignment History MVP · Nadzila

This guide is the Android-side implementation contract. Follow `Assignment-API-Contract-v1.md`. Do not independently change database or API behavior.

## 1. Stack and architecture

- Kotlin + Jetpack Compose.
- Use the project's selected/installed Supabase Kotlin client and existing authentication/session architecture.
- Keep data access in a repository/data layer; Compose UI must not call Supabase directly.
- Use the authenticated user's session for protected requests.
- Use only the anon/publishable key in the app. Never embed `service_role`.
- Reuse the project's existing Supabase client and dependency versions; do not introduce a second client or upgrade major dependencies without review.

Suggested separation:
- `AssignmentRepository`: assignment list/detail and related data.
- `AssignmentProgressRepository` or methods within `AssignmentRepository`: progress reads and RPC.
- `AssignmentLabelRepository`: label operations.
- `AssignmentFileRepository`: Storage upload/download and metadata.
- UI/ViewModel layer: state, validation feedback, and event handling.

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

UI role checks are convenience only. PostgreSQL RLS is authoritative.

## 3. Shared data model

Use Kotlin DTOs with nullable optional fields and ISO timestamp parsing. Suggested model:

```kotlin
data class AssignmentDto(
    val id: String,
    val class_id: String,
    val subject_id: String?,
    val title: String,
    val description: String?,
    val assigned_at: String,
    val due_at: String?,
    val status: String,
    val archived_at: String?,
    val subject: SubjectDto?,
    val files: List<AssignmentFileDto>,
    val my_progress: AssignmentProgressDto
)

data class AssignmentProgressDto(
    val status: String,
    val completed_at: String?,
    val updated_at: String?
)

data class AssignmentFileDto(
    val id: String,
    val assignment_id: String,
    val storage_path: String,
    val file_name: String,
    val mime_type: String,
    val file_size: Long,
    val created_at: String
)
```

Adapt serialization annotations to the actual Kotlin serialization library and DTO conventions already used in the repository. Keep JSON field names snake_case unless the existing serializer maps them explicitly.

## 4. Assignment list and detail

Query through the Supabase Data API using the authenticated session. Support:
- `status`, default `active`.
- `subject_id`.
- Case-insensitive title search.
- Optional deadline range.
- Pagination: default 20, maximum 100.
- Stable order: `assigned_at DESC, id DESC`.

Fetch related file metadata and progress in bounded batch queries for the current page. Avoid one network request per assignment. If no progress row exists, present `not_started` locally; do not create a database row just by viewing a task.

Overdue is derived from `due_at` and progress. Do not persist an overdue status.

## 5. Progress

Student:
- Can read and update only own progress.
- Allowed values: `not_started`, `in_progress`, `completed`.
- Call RPC `set_assignment_progress` with `p_assignment_id` and `p_status`.
- Do not send `student_id`, `completed_at`, or timestamps.
- Refresh the changed progress after success.

Admin:
- Can read all class progress.
- Can correct student progress through the admin-authorized operation documented by backend.
- Do not pass arbitrary student IDs to the student self-service RPC.

WalKel:
- Can read all class progress.
- Cannot mutate progress.

Archived assignments are read-only for progress in v1.

## 6. Labels

- Student can create public/private labels.
- Student can edit/delete only own labels.
- Student sees public labels plus own private labels.
- Admin sees and manages all labels.
- WalKel has no label access and must not query the label table or label RPC.
- Maximum five public labels per assignment across all students.
- Handle `PUBLIC_LABEL_LIMIT_REACHED` by showing a clear message and refreshing labels.
- Trim input before submission; backend validates again.

Do not expose private labels in notifications, shared state, logs, or caches belonging to another user.

## 7. Photo upload and display

Bucket: `assignment-photos` (private). Allowed types: JPEG, PNG, WebP. Maximum: 10 MB.

Admin upload sequence:
1. Validate MIME type and file size locally.
2. Obtain the assignment's `class_id`.
3. Create a UUID filename with the correct extension.
4. Upload to `{class_id}/{assignment_id}/{file_uuid}.{ext}` using the authenticated Storage session.
5. Insert metadata into `assignment_files`.
6. If metadata insertion fails, attempt to remove the uploaded object using the admin session and report cleanup failure if it also fails.
7. Refresh file metadata.

For display/download, use authenticated Storage download and render the resulting bytes. Do not use a public URL or persist a permanent signed URL. Students and WalKel can read class photos but cannot upload, update, or delete them.

## 8. Automatic archive and retention

There is no manual archive button in v1. The backend scheduler archives an active task once 0–9 students remain incomplete. Missing progress rows count as incomplete. At 10 or more incomplete students, the task stays active regardless of age.

Display `status` and `archived_at` from the backend. Never decide archive eligibility on Android. Archived tasks are read-only for progress. File deletion is scheduled 30 days after archive and may be delayed by admin retain protection.

## 9. Error handling

Normalize backend errors into:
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

Do not expose raw PostgreSQL messages, stack traces, policy details, or secrets in UI. Handle network loss, expired sessions, retries, and cancellation. Do not automatically retry non-idempotent upload operations without checking whether the object already exists.

## 10. Security and lifecycle checklist

- [ ] No service-role key in APK, source, resources, or build configuration.
- [ ] Authenticated session used for all protected requests.
- [ ] RLS is treated as authoritative.
- [ ] Cross-class records are not displayed.
- [ ] WalKel does not query labels.
- [ ] Private labels are isolated to owner/admin.
- [ ] File upload path follows the required class/assignment/UUID format.
- [ ] Only Admin sees upload/delete controls.
- [ ] Download uses authenticated Storage access.
- [ ] Progress timestamps are server-controlled.
- [ ] No manual archive operation exists in UI.
- [ ] Loading, empty, offline, and permission-denied states are handled.

## 11. Handoff checklist

Test with Admin, Student, and WalKel sessions:
- Assignment list/detail and filters.
- Cross-class denial.
- Student own-progress update.
- Admin progress correction.
- WalKel read-only progress.
- WalKel complete label denial.
- Student private-label isolation.
- Public label limit.
- Photo upload/download permissions.
- Automatic archive status rendering.
