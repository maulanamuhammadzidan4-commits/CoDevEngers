# CoDevEngers Developer Documentation

CoDevEngers is a class management platform for class 11 RPL 1.

## Stack
HTML, CSS, vanilla JavaScript; Supabase (Auth, PostgreSQL, RLS); Android with Kotlin, Jetpack Compose and WebView.

## Repository
```
frontend/pages/landing/     Public pages
frontend/pages/dashboard/   Login, password change, member dashboard
backend/supabase/           Migrations and config
backend/scripts/            Provisioning and test scripts
android/                    Android app (bundles frontend/pages as assets)
docs/                       This documentation
```

## Team
| Member | Responsibility |
|---|---|
| Zidan | Project manager, architecture, backend, database |
| Fazril | Web frontend (Dashboard ) |
| Kayla | Web frontend (Landing page) |
| Nadzila | Android |
| Claude | Supabase Auth integration assistant |

## Documents
- [Architecture](ARCHITECTURE.md)
- [Authentication](AUTHENTICATION.md)
- [Database](DATABASE.md)
- [Development status](DEVELOPMENT_STATUS.md)
- [Integration notes](INTEGRATION_NOTES.md) (read this first: open issues per person)
- [Changelog](CHANGELOG.md)

## Status
Authentication is implemented and tested against a mocked Supabase API, not the live project. Dashboard data is still sample data in LocalStorage.
