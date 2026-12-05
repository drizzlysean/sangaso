# Sangaso Admin, Firebase and Website Delivery

**Date:** 2026-12-05
**Scope:** Production admin control plane on the website, granular staff roles, server-side audit, Firestore rules, and backend deployment. Android `1.0.3+9` was already published to Closed testing - Alpha and was not rebuilt (no app code changes in this delivery).

## Verdict

**CORE DELIVERY PASS. FIRST SUPER ADMIN PROVISIONED.**

The trusted cPanel backend and the website admin console are deployed and live. Firestore rules are deployed and enforce the new role model. The verified owner (`sangosazm@gmail.com`, UID `yiJuiwQqoAV5EGiGU1ReCF06Mce2`) signed in on `https://sangaso.com/admin`; the backend provisioned the first `super_admin`, and **exactly one** `admin.bootstrap` audit entry exists. `GET /v1/admin/context` returns `role: super_admin` with all 18 permissions, and the dashboard loads live data. No other administrator was created or modified, and no duplicate audit entries were written.

## Deployed surfaces

| Surface | Location | Status |
|---|---|---|
| Backend API | `https://api.sangaso.com` (cPanel Passenger, `/home/chriss/sangaso-api`) | PASS - new `dist/` uploaded (76 files), Passenger restarted, health OK |
| Admin console | `https://sangaso.com/admin` (cPanel doc root `/home/chriss/public_html`) | PASS - HTTP 200, new SPA served, `<base href="/">` resolves assets/API |
| Firestore rules | `ondemand-a16d1` | PASS - compiled and released |
| Android | Closed testing - Alpha, `1.0.3+9` | PASS (unchanged; no new build required) |

## Backend changes

- Granular staff roles: `super_admin`, `admin`, `moderator`, `support`, `operations` (`src/domain/roles.ts`).
- Permission map enforced server-side, with live Auth re-read on every privileged request (`src/middleware/staff.ts`).
- Append-only, redacted audit writer (`src/domain/audit.ts`); snapshots redact `fcmTokens`, password and token keys.
- Owner-only first-admin bootstrap `POST /v1/admin/bootstrap`:
  - Requires a valid Firebase ID token.
  - Restricted to UID `yiJuiwQqoAV5EGiGU1ReCF06Mce2` and verified `sangosazm@gmail.com`.
  - Refuses with `409` if a different `super_admin` already exists.
  - Sets `admin: true`, `staff: true`, `role: 'super_admin'` while preserving unrelated claims.
  - Writes an `admin.bootstrap` audit entry.
- Admin API: context, overview, users (list/get/moderate/role/disabled/revoke/password-reset/email/claims), services, bookings + cancel, reviews + moderate, reports + resolve, user reports, messages, notifications list/send, admins, audit.
- Admin broadcasts are idempotent through the outbox (`enqueueNotification` + bounded immediate processing).
- Tests: `npm test` - **102 tests, 102 pass, 0 fail** (includes bootstrap authorization tests).

## Website changes

- Admin mutations now call `https://api.sangaso.com` with the Firebase ID token; the browser no longer mints claims.
- Role-aware navigation: each admin pane is gated by the permission returned from `/v1/admin/context`.
- Dashboard reads `/v1/admin/overview` (server-aggregated) so every staff role sees only what it may read.
- New admin sections: Reports, Notifications, Team & Roles, Audit Log.
- `/admin` route added in `.htaccess`; `<base href="/">` keeps relative assets and API paths correct under `/admin`.
- The admin console remains on the website; the mobile app is not a control plane.

## Firestore rules changes

- Staff reads/moderations split by role (`canReadUsers`, `canModerateUsers`, `canReadServices`, `canModerateServices`, `canReadBookings`, `canResolveBookings`, `canReadReviews`, `canReadMessages`, `canReadNotifications`, `canReadReports`, `canReadAudit`).
- Staff role changes remain backend-only: `staffRole` is not client-writable and is not in the staff update allow-list.
- `adminAuditLogs`, `reports`, `notificationOutbox`, `notificationDeliveries`, `bookingAdminActions` and `apiIdempotency` are backend-only for writes; reads are limited to the appropriate staff roles.
- `publicProfiles` remains public-read, backend-write-only.
- Review hiding is enforced by the backend/UI projection, not by a per-document rule, because a per-document `isHidden` check would invalidate existing `providerId`-only list queries.

## Verification evidence

| Check | Result | Evidence |
|---|---|---|
| Backend build | PASS | `npm run build` clean |
| Backend test suite | PASS | 102/102 tests |
| Backend upload | PASS | 76/76 files uploaded to `/home/chriss/sangaso-api/dist` |
| Passenger restart | PASS | `tmp/restart.txt` written 2026-12-05T12:59:42Z |
| API health | PASS | `GET /health` -> `200 {"status":"ok","service":"sangaso-api"}` |
| Admin route presence (no auth) | PASS | `overview`, `reports`, `audit`, `admins`, `bootstrap` -> `401` (not `404`) |
| Admin route authz (real non-staff user) | PASS | `context`, `overview`, `users`, `audit`, `bootstrap` -> `403 forbidden` |
| Bootstrap authz (non-owner) | PASS | Real signed-in non-owner -> `403 forbidden`; unit tests cover owner/non-owner/conflict |
| Worker endpoint authz | PASS | `POST /internal/worker/process-outbox` without secret -> `401` |
| CORS preflight | PASS | `OPTIONS /v1/admin/context` from `https://sangaso.com` -> `204`, `Access-Control-Allow-Origin: https://sangaso.com` |
| Website `/admin` | PASS | `GET https://sangaso.com/admin` -> `200`, contains `pane-adm-audit`, `ADMIN_CTX`, `API_BASE` |
| Website root | PASS | `GET https://sangaso.com/` -> `200`, no PHP fatal/parse errors |
| Website JS parse | PASS | Extracted script blocks pass `node --check`; all new admin functions are `function` in the live page |
| Rules: unauthenticated users | PASS | Firestore REST -> `403 PERMISSION_DENIED` |
| Rules: unauthenticated audit | PASS | `403 PERMISSION_DENIED` |
| Rules: unauthenticated outbox | PASS | `403 PERMISSION_DENIED` |
| Rules: unauthenticated reports | PASS | `403 PERMISSION_DENIED` |
| Rules: unauthenticated reviews | PASS | `403 PERMISSION_DENIED` |
| Rules: public profiles | PASS | `200` (public projection) |
| Rules: public active services | PASS | `200` for `isActive == true` |
| Rules: non-staff own profile | PASS | `200` |
| Rules: non-staff users list | PASS | `403 PERMISSION_DENIED` |
| Rules: non-staff audit/reports | PASS | `403 PERMISSION_DENIED` |
| Rules: non-staff own FCM tokens | PASS | `200` |
| Rules: non-staff authenticated reviews | PASS | `200` (authenticated read preserved) |
| Website admin UI with staff token | PASS | Live `/admin` with real `super_admin` session; all panes render |
| Live `super_admin` claims + audit entry | PASS | `admin/staff=true`, `role=super_admin`, `staffRole=super_admin`; exactly one `admin.bootstrap` (`2026-12-05T14:00:22.304Z`) |
| Outbox cron confirmation | BLOCKED | cPanel UAPI `Cron` module unavailable; crontab not readable from the account |
| Production Play submission | BLOCKED | Play production eligibility + owner-only trader declaration (deadline Feb 2027) |
| Website remote push | BLOCKED | Website remote returns "Repository not found"; local commits only |

## Owner action completed (2026-12-05)

1. Opened `https://sangaso.com/admin` in the existing Edge session.
2. Signed in with **`sangosazm@gmail.com`** (verified; `google.com` provider).
3. The page called `POST /v1/admin/bootstrap` once automatically; it was not repeated and no duplicate audit entries were created.
4. Verified server effects: claims `admin: true`, `staff: true`, `role: "super_admin"`; `users/yiJuiwQqoAV5EGiGU1ReCF06Mce2.staffRole = "super_admin"`; app-facing `role` preserved as `seeker`; exactly one `admin.bootstrap` entry in `adminAuditLogs`.
5. `GET /v1/admin/context` -> `200` `role: super_admin` with all 18 permissions; dashboard + all admin panes load.

No other administrator accounts were created or modified.

## Safeguards observed

- No signing key generated, replaced, or exposed.
- No service-account JSON, passwords, cookies, session tokens or GitHub secrets printed.
- No force-push, no push to master, no push to the fork.
- No paid billing changes or payment methods added.
- No duplicate booking/profile/notification processing introduced.
- No PASS claimed for tests, deployment or owner bootstrap that were not actually executed.

## Local commits (not pushed)

- `app` `37ae240` - Secure Firestore rules for granular staff roles and backend-only collections.
- `Sangaso WEBSITE` `c3b2750` - Wire admin console to trusted API with granular role gating.
