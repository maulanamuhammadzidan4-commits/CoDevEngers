# Architecture

## Implemented
```mermaid
flowchart LR
  A[Android WebView] -->|file:///android_asset| F[Static frontend]
  B[Browser] --> F
  F -->|supabase-js| AU[Supabase Auth]
  F -->|select own profile| DB[(PostgreSQL + RLS)]
  AU -->|password change trigger| DB
```
- Static pages, no build step, no custom server.
- The dashboard creates one client, `window.cdeSupabase`, in `assets/js/supabase-client.js`.
- The landing pages have their own client (`landing/assets/js/supabase-client.js`), configured by `config.js`.
- `dashboard.js` is a hash-routed single page (`#/home`, `#/absensi`, ...).
- Android adds `frontend/pages` as an asset source set and loads the landing page; the dashboard is reached by relative links.

## Data relationships
`classes` 1-N `profiles`, `subjects`, `lesson_schedules`, `duty_groups`, `duty_schedules`, `assignments`, `attendance_sessions`. `profiles.id` references `auth.users.id`. See [DATABASE.md](DATABASE.md).

## Roles
`admin` manages data, `student` reads permitted data, `walkel` is read-only and submits change requests. RLS is the security boundary; the UI only controls what is shown.

## Decisions
- Username login through synthetic email addresses.
- Public registration disabled (project setting, not verifiable from this repository).

## Planned (not implemented)
Dashboard reads and writes against Supabase; execution of approved change requests; native Android Supabase integration.
