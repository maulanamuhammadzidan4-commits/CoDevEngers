# Authentication

All paths are under `frontend/pages/dashboard/`.

| File | Purpose |
|---|---|
| `assets/js/supabase-client.js` | Client: `persistSession`, `autoRefreshToken`, publishable key |
| `login.html`, `assets/js/auth-login.js` | Sign in |
| `change-password.html`, `assets/js/auth-change-password.js` | Forced password change |
| `assets/js/dashboard.js` (`initializeAuth`) | Route guard, role, logout |

## Login
1. Username must match `^[a-z0-9._-]+$`.
2. `email = username + "@login.codevengers.invalid"`
3. `signInWithPassword`. Rejected credentials give one generic message; network, 429 and 5xx errors give an "unavailable" message.
4. Own profile is selected from `profiles`.
5. `must_change_password` true goes to `change-password.html`, otherwise `dashboard.html`.

## Password change
Requires a session. Minimum 6 characters and matching confirmation, then:
```js
await window.cdeSupabase.auth.updateUser({ password });
```
The trigger `on_auth_user_password_changed` sets the flag to false. The frontend never writes it. It re-reads the profile before redirecting.

## Dashboard guard
Session, profile, role (`admin`, `student`, `walkel`) and flag are checked before content is shown. A failed profile request shows retry and exit buttons. Pages restored from the back/forward cache reload. `SIGNED_OUT` redirects to login.

## Logout
`auth.signOut()` with the default scope, which ends the user's sessions on all devices.

## Role-based UI
"Lapor absensi" is shown to students only. The task status selector is hidden for `walkel`. Admin controls use `isAdmin()`. This is presentation only.

## Known limitations
- The flag is enforced only by the frontend. A user with an unchanged password can still call the API directly.
- `getSession()` reads the stored session; data access is still validated by the server.
- See [INTEGRATION_NOTES.md](INTEGRATION_NOTES.md) for the password reset issue.

## Manual test (use a dedicated test account)
1. Wrong password: generic error.
2. First login: lands on password change; opening `dashboard.html` returns there.
3. Reuse the current password: "must be different" message.
4. Set a new password: dashboard opens; reload keeps the session.
5. Logout, then press Back: dashboard must not be usable.
6. Open `dashboard.html` in a private window: redirects to login.
