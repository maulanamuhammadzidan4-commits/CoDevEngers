# Integration Notes

## Changes made
See [CHANGELOG.md](CHANGELOG.md). No migration, Kotlin or HTML file was modified.

## Interfaces to preserve
- `window.cdeSupabase`, and script order: supabase-js, `supabase-client.js`, page script.
- IDs: `login-form`, `username`, `password`, `toggle-password`, `login-submit`, `login-message`, `change-password-form`, `new-password`, `confirm-password`, `toggle-new`, `change-submit`, `change-message`, `strength-bar`, `strength-text`.
- `body.auth-checking` on the dashboard, and `data-act="logout"`.
- Relative links between pages.

## Zidan: decisions and fixes
### 1. High: password reset disables the forced change
`reset-all-user-passwords.js` changes the password hash, so the trigger sets `must_change_password = FALSE`, even for accounts that never changed it. Those accounts then keep the shared password with no prompt. Reproduced on local PostgreSQL 16.

Proposed, after a successful `updateUserById` in that script:
```js
const { error: flagError } = await supabase
  .from("profiles")
  .update({ must_change_password: true })
  .eq("id", item.user.id);
if (flagError) console.error(`FLAG FAILED: ${item.username}`);
```
If the script has already been run, check which accounts still use the shared password and set their flag to true.

### 2. Medium: students cannot read their attendance sessions
In "Students read own attendance sessions", the unqualified `id` resolves to `attendance_records.id`. Reproduced locally: the student saw 1 record and 0 sessions. Proposed new migration:
```sql
DROP POLICY "Students read own attendance sessions" ON public.attendance_sessions;
CREATE POLICY "Students read own attendance sessions"
ON public.attendance_sessions FOR SELECT TO authenticated
USING (EXISTS (
  SELECT 1 FROM public.attendance_records ar
  WHERE ar.session_id = attendance_sessions.id
    AND ar.student_id = (SELECT auth.uid())
));
```
### 3. Medium: verify table grants
```sql
SELECT has_table_privilege('authenticated', 'public.profiles', 'SELECT');
```
If false, login fails at profile retrieval. Add explicit grants in a migration so a fresh project works.

### 4. Medium: should RLS enforce `must_change_password`?
Today only the frontend does.

### 5. Low
`walkel` is read-only, but the UI still lets them post appreciation and anonymous messages (sample data). Decide whether to allow this.

## Fazril
- Do not use `load()`/`save()` data as a source of role or identity.
- Sample data in `cde_dash_v1` is shared by every account on the same browser and matched by display name.
- The Tailwind CDN URL has no version.

## Nadzila
- The dashboard hardcodes the Supabase URL and publishable key; `USE_DUMMY_DATA` and `local.properties` do not affect it.
- Tailwind, supabase-js and Lucide load from CDNs, so pages need network access.
- `canGoBack` is updated only in `onPageFinished`; hash navigation may not update it. `doUpdateVisitedHistory` is worth testing.
- Verify on a device: session survives app restart, Back after logout, login requests from the `file://` origin.
