# Database

Source: `backend/supabase/migrations/`. The live database was not inspected.

## Tables
| Table | Important columns |
|---|---|
| `classes` | id, name, academic_year |
| `profiles` | id, class_id, full_name, username, role, must_change_password, student_number, phone_number, bio, avatar_url |
| `subjects` | class_id, name, teacher_name |
| `lesson_schedules` | class_id, subject_id, day_of_week, start_time, end_time, room |
| `duty_groups` | class_id, name |
| `duty_group_members` | duty_group_id, student_id |
| `duty_schedules` | class_id, duty_group_id, duty_date, notes |
| `assignments` | class_id, subject_id, title, description, due_at, attachment_path, created_by |
| `attendance_sessions` | class_id, subject_id, session_date, created_by |
| `attendance_records` | session_id, student_id, status (`present`, `late`, `absent`, `excused`), note, marked_by |
| `change_requests` | requested_by, target_table, target_id, action, proposed_data, status, required_approvals |
| `change_request_approvals` | request_id, admin_id, status, note |

## Roles
Enum `app_role` contains `admin`, `student`, `walkel`, `guest`; a constraint forbids `guest` on profiles.

## RLS
Enabled on all tables. Admins manage operational tables and can only read `change_requests`. `walkel` reads. Students read their class data, own profile, own attendance, own requests.

## Functions and triggers
- `current_app_role`, `is_admin`, `is_walkel`, `current_user_class_id`: RLS helpers.
- `protect_profile_identity`: blocks role/id changes by signed-in users.
- `validate_change_request_approval`, `update_change_request_status`: approval workflow (4 for students, 1 for walkel).
- `enforce_auth_user_limit`: maximum 37 Auth users.
- `handle_auth_password_change`: clears `must_change_password` on any password hash change.
- `get_student_contact_directory()`: names, student numbers and phone numbers for signed-in users.

## Limitations
- Approved requests are not applied to the target table.
- No migration grants table privileges to `authenticated`; access relies on project default privileges.
- Dashboard attendance values (`hadir`, `izin`, `sakit`, `alpa`) differ from the database enum, and the dashboard's verification state has no column.
