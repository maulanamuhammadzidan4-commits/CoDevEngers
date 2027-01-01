# Changelog

## 2027-01-01 Assignment MVP hardening (not deployed)
- Class-scoped assignment access, archived immutability, `archive_assignment`, photo bucket and upload guard.
- `profiles.class_id` can no longer be changed by signed-in users.

## 2027-01-01 Assignment MVP backend, M2-M4 (not deployed)
- Added three migrations, local tests and [ASSIGNMENT_BACKEND_IMPLEMENTATION.md](ASSIGNMENT_BACKEND_IMPLEMENTATION.md).
- Client DELETE on `assignments` is revoked.

## 2027-01-01 (based on commit a97e87f)
| Change | File (under `frontend/pages/dashboard/`) | Reason |
|---|---|---|
| Separate service errors from wrong credentials | `assets/js/auth-login.js` | Outages were reported as a wrong password |
| Redirect with `location.replace` | `auth-login.js`, `auth-change-password.js`, `dashboard.js` | Back button returned to auth pages |
| Clear messages for reused or weak password and failed verification | `assets/js/auth-change-password.js` | Generic message hid the cause |
| Retry/exit screen when access cannot be verified | `assets/js/dashboard.js` | Network errors showed "profile not found" with no way out |
| Reject `guest` like any unknown role; recheck cached pages | `assets/js/dashboard.js` | Match the database constraint; protect Back navigation |
| Student-only attendance report; no task status control for `walkel` | `assets/js/dashboard.js` | `walkel` is read-only |
| Update description of authentication | `README.md` | It described a simulation |
| Add developer documentation | `docs/` (repository root) | Team communication |
