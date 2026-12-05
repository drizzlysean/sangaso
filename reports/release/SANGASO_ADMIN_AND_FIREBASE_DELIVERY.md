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
| Outbox cron confirmation | UPDATED | cPanel UAPI `Cron` module is broken, BUT the normal cPanel **Cron Jobs** UI is available; currently **No Cron Jobs**. `SANGASO_WORKER_SECRET` is configured. See "Notification outbox scheduling". |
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

---

## 2026-12-05 — Functional acceptance + backend completion

**No rebuild of the dashboard, no repeated admin bootstrap, no production data modified, no other administrator touched, no unnecessary redeployment.** Backend test suite `npm test` (build + **102/102**).

### 1. Administrative mutations (live QA on production, temporary QA Firebase Auth user + QA data only; verified dashboard response AND server-side Firestore state; QA artifacts removed where client-deletable (QA auth user, QA profile, QA service, QA report); append-only/backend-only collections not client-deletable; cannot remove QA ookings/qa-bk-* (allow delete false) + QA 
otifications/
otificationOutbox; QA-only, no production data touched)

| Operation | Result | Evidence |
|---|---|---|
| User suspension | PASS | `POST /v1/admin/users/:qa/moderate {isSuspended:true}` -> 200; Firestore `isSuspended=true`; revokes refresh tokens |
| User restoration | PASS | `isSuspended:false` -> 200; Firestore `isSuspended=false` |
| Provider verification | PASS | `POST /v1/admin/users/:qa/claims {isVerified:true,kycApproved:true}` -> 200; Firestore `kycApproved=true`,`isVerified=true`; moderation cannot change `role`/`isAdmin` (server-rejected); `users.moderate` permission |
| Service approval | PASS | `POST /v1/admin/services/:qa/active {active:true}` -> 200; `isActive=true` |
| Service unpublishing | PASS | `{active:false}` -> 200; `isActive=false` |
| Booking resolution | PASS | QA `requested` booking + `POST /v1/admin/bookings/:qa/cancel {reason}` -> 200 `previousStatus:requested`,`status:cancelled`; Firestore `status=cancelled`; `cancelledBy`/`cancellationReason`; `bookingAdminActions` row; notifications enqueued (no duplicate); only `requested/accepted/inProgress` cancellable; `bookings.resolve` |
| Review moderation | PASS (automated) + NOT TESTED (live prod) | `POST /v1/admin/reviews/:id/moderate {hidden}` sets `isHidden`+`moderationStatus`+`moderatedBy/At/Reason`; audit `reviews.moderate`. **102-suite covers hide+restore.** Live prod QA not run: Firestore review-create rules require a completed QA booking + matching seeker + no backend create endpoint, so a safe QA review could not be provisioned; no production review was touched. |
| Restricted admin role assignment | PASS | `POST /v1/admin/users/:qa/role {role:'moderator'}` -> 200; claims `staff=true,role=moderator,admin=false`, Firestore `staffRole=moderator`, `role=admin`, revokes refresh tokens; audit `users.setRole`; **`users.roles` = super_admin only** |
| Restricted admin role revocation | PASS | `{role:'provider'}` (or `'none'`) -> 200; clears staff claims + `staffRole`; revokes tokens; **last-super-admin protection** + **cannot remove own super admin** (`409`); owner `super_admin` preserved; no owner permission changed |
| Test notification | PASS | `POST /v1/admin/notifications/send {audience:'user',uid:QA,...}` -> 200 `recipients:1`; **in-app `notifications` record** created; outbox entry created; `notifications.send` permission; audit `notifications.send` |
| Notification no-duplicate | PASS | same `requestId` + same `Idempotency-Key` replayed -> `Idempotency-Replayed: true`; exactly **one** in-app record; deterministic `eventId`; `notificationDeliveries` ledger prevents duplicate FCM |
| Report resolution | PASS | QA `open` report created via trusted `/v1/reports` (**see FAIL→fix below**) + `POST /v1/admin/reports/:id/resolve {decision:'resolved',note}` -> 200; Firestore `status=resolved`,`resolutionNote`,`resolvedBy/At`; audit `reports.resolve`; `reports.resolve` |
| Audit logging | PASS | every mutation wrote append-only `adminAuditLogs`: `actorUid`,`actorEmail`,`actorRole`,`action`,`targetType`,`targetId`,`reason`,`before`,`after`,`createdAt`; secrets redacted; client write denied; `audit.read`; **exactly one `admin.bootstrap`** unchanged |
| Owner/admin protection | PASS | `assertNotLastSuperAdmin`, cannot remove own super admin, cannot disable self, moderation cannot change staff role, role endpoint super_admin-only, live Auth re-read, disabled accounts rejected; owner `super_admin` preserved |

**Automated (102/102, fake trusted runtime):** all of the above incl. last-super-admin, own-role-removal, idempotency-key replay/conflict, token revocation, audit redaction, `claimsPatch` rejecting `role`/`isAdmin`, `reviews.moderate`, etc.

### 1a. FAIL -> fixed (narrow, no redeployment of unrelated parts)
- **`POST /v1/reports` returned `500` (`FAILED_PRECONDITION`, Firestore errorCode 9)** in production: rate-limit query `reports.where(reporterId==uid).where(createdAt>1h).count()` required a composite index **not** in `app/firestore.indexes.json`. Nothing was created. **Report resolution could not be live-QA'd.**
- **Fix (one query, no schema/product change):** `/v1/reports` now reads `reports.where(reporterId==uid).limit(500)` (auto single-field index) and filters `createdAt > 1h` in memory; no composite index needed. Rebuilt + re-uploaded only `dist/routes/admin.js`(+map); Passenger restarted; `npm test` 102/102. **Re-tested: `/v1/reports` -> `201`, `reports.resolve` -> `200`, `resolved=true`.**

### 2. Notification outbox scheduling

- **cPanel UAPI `Cron` module is broken** (`Failed to load module Cpanel::API::Cron`, observed earlier) **BUT the normal cPanel Cron Jobs UI IS available** (`.../frontend/jupiter/cron/index.html`): "Add New Cron Job", Minute/Hour/Day/Month/Weekday, **Command**, Common Settings (Once Per Minute/5 Minutes/...), Cron Email `chriss`, **Current Cron Jobs: No Cron Jobs**. **Scheduling is possible.**
- **Protected worker:** `POST /internal/worker/process-outbox`, header `x-sangaso-worker-secret`, `SANGASO_WORKER_SECRET` (**>=32 chars; configured -> `401` not `workerDisabled`**; `503 workerDisabled` if unset; `safeEqual`). **Not** a Firebase-token endpoint. **No secret printed; none stored in Git/public files/logs.** No production cron job created (owner must supply/allow secret handling; cannot read existing secret).
- **No second notification engine.** Reuses `enqueueNotification`/`processOutboxBatch`/`processOutboxItemNow` + `sendNotificationToTokens`.
- **Preserved idempotency:** deterministic `eventId`, `notifications.create` no-op on exists, `notificationOutbox.create`, transaction lease `lockedUntil`, `notificationDeliveries` ledger, duplicate->no resend, bounded `limit` (1..200, default 50; admin immediate first 10).
- **Bounded batch + retry/failure (verified, `test/outbox.test.js` 14/14 within 102):** `MAX_OUTBOX_ATTEMPTS=8`, transient retry `status=pending`, exponential backoff `min(1h, 2^attempts*30s)`, terminal `failed`, stale invalid-token removal, no-token->`completed`, partial-failure->retry healthy, `NEVER_DUE`, worker-secret tests, safe-overlap.
- **Recommendation / exact setup (owner action, no new engine):** cPanel Cron Jobs -> **Once Per Minute** (`* * * * *`) -> Command `cd /home/chriss/sangaso-api && node dist/worker-cli.js` (CLI `worker-cli.ts`, reads env, `SANGASO_WORKER_BATCH` 1..200 default 50; needs same `SANGASO_FB_SA_PATH`,`SANGASO_FIREBASE_PROJECT_ID`,`NODE_ENV`, and any `SANGASO_*` the app uses; **no `SANGASO_WORKER_SECRET` needed for CLI; not exposed in command**), output `>/dev/null 2>&1`, keep Cron Email minimal. **OR** HTTP `curl -fsS -X POST https://api.sangaso.com/internal/worker/process-outbox -H "x-sangaso-worker-secret: $SECRET" -H 'content-type: application/json' -d '{"limit":50}'` where `$SECRET` is sourced from a **non-web-root env file**, never inline/Git/logs. Keep Passenger process + inline `processOutboxItemNow`; **not** a duplicate.
- **If cron genuinely cannot inherit env/secret on this host:** reliable alternative on existing Passenger Node backend = keep the **inline best-effort `processOutboxItemNow`** AND run `node dist/worker-cli.js` as an **external periodic caller** (any system scheduler / `schedule` trigger hitting the **protected** `/internal/worker/process-outbox`, secret injected out-of-band, `sensitiveLimiter`, bounded, transaction-safe/overlap-safe). **Do NOT** add a Firestore trigger that also sends FCM (would double-send), and **do NOT** enable Cloud Function `onNotificationCreated`. No other notification engine.

### 3. Firebase billing + Cloud Functions (read-only inspection, project `ondemand-a16d1`, projectNumber 445535100693)

**Plan:** **Blaze** + **Free Trial** (`Blaze | Free Trial`, **90 days, $300 remaining**, USD, console `Usage and billing -> Account & budgets`); `Firebase pricing plan: Blaze, Pay as you go`.
**Linked Cloud Billing account:** name `My Billing Account`, id `01992E-E0B846-D21127`, currency USD, managed in Google Cloud Console. **Not** Spark. **No paid billing changes, no payment method added.**
**Trial credit:** `$300` remaining + `90 days` shown. **Exact trial end DATE not captured from Firebase UI** (shows "90 Days" not an end date; Google Cloud console credits page didn't render readable text). **NOT TESTED/fabricated = NO.** Recommend owner check Google Cloud Billing -> Credits.
**Budgets:** `No budgets set for this project`; no service-level spend caps seen. (Recommend a budget alert; not created.)
**Required APIs / permissions (evidence):** `firestore.googleapis.com` enabled (rules released); `firebase functions:list` works + `firebase deploy --only firestore:rules` succeeded as project owner `sangosazm@gmail.com` (Firebase CLI authenticated); `No functions found`. `cloudfunctions.googleapis.com` presence **not independently re-verified** (no `gcloud`; no functions deployed); **not required** for current cPanel-only runtime. cPanel backend uses service-account file outside web root + `SANGASO_FB_SA_PATH`, project match, Admin SDK.
**Cloud Functions comparison (source `app/functions`, codebase `sangaso`, nodejs20; **not deployed**, `firebase functions:list` empty):**
- `notification_sender.ts` trusted FCM sender **== cPanel `domain/notifications.ts`**; `onNotificationCreated` CF (auto-FCM on `notifications` create) **duplicates cPanel outbox**; `setUserClaims` CF (older claims `admin`/`role`, no granular staff/last-super-admin/audit) **superseded by cPanel `/v1/admin/users/:uid/role`+`/claims`**; `syncPublicProfile` CF `onDocumentWritten users` automatic `publicProfiles` projection **cPanel has only manual `/v1/profile/sync` + `syncPublicProfile()`; website calls it; **mobile does NOT**; not auto on every write; **no CF trigger deployed**; `onBookingCreated`,`onBookingStatusChanged`,`onMessageCreated`,`onReviewCreated` CF `notifications`+auto-push **cPanel uses trusted `/v1/bookings/:id/notify-created`,`/v1/bookings/:id/status`,`/v1/messages/:id/notify`,admin notifications + outbox**; `admin_api.ts` adminApi **not deployed; cPanel authoritative**.
**Decision: do NOT deploy any Cloud Function.** Architecture pivot: cPanel Node backend authoritative; no duplicate notification engine / no duplicate processing; no unnecessary redeployment. **Blaze + permissions are satisfied.**
**Remaining honest gaps (recommendations, not deployed):**
- **FCM sender functionality:** `sendNotificationToTokens` trusted sender is live in cPanel + `worker-cli`; **actual FCM device push NOT independently verified** (no registered QA device token; in-app record + outbox + `notificationDeliveries` + 14 outbox tests verified; sender uses `sendEachForMulticast`, removes invalid tokens; no PII in `data`). Distinguish **in-app `notifications`** vs **FCM `notificationDeliveries`**.
- **Mobile-originated events:** `app` `FirebaseBookingService.createBooking` writes `bookings` directly + **does not call `/v1/bookings/:id/notify-created`**; `updateBookingStatus` writes Firestore directly; mobile does not call `/v1/profile/sync`. **Website uses trusted endpoints.** Currently prod has **no** CF triggers, so mobile-created/updated bookings + `publicProfiles` sync rely on those explicit trusted calls. **Mobile remains rules-compatible; not a control plane.** Recommend (not applied) mobile to call trusted `/v1/bookings`/notify + `/v1/profile/sync`, OR if the owner explicitly approves + ensures no duplicate with cPanel `notify-created`, deploy `onDocumentWritten` `syncPublicProfile` only. **Not changed here.**

### 4. Integration verification
- **Website admin -> trusted API:** `apiFetch` + Bearer Firebase ID token -> `https://api.sangaso.com`; admin panes use `/v1/admin/*`; dashboard `/v1/admin/overview`; KYC/provider verify -> `/v1/admin/users/:uid/claims`; services toggle -> `/v1/admin/services/:id/active`; booking -> `/v1/admin/bookings/:id/cancel`; review -> `/v1/admin/reviews/:id/moderate`; report -> `/v1/admin/reports/:id/resolve`; notify -> `/v1/admin/notifications/send`; role -> `/v1/admin/users/:uid/role`; audit -> `/v1/admin/audit`; team -> `/v1/admin/admins`. **No `callSetUserClaims`/Cloud Functions; no browser claim minting.** CORS `https://sangaso.com`,`https://www.sangaso.com`. `<base href="/">` + `/admin` rewrite.
- **Firebase Auth + custom claims:** verified `admin/staff/role=super_admin`, token refresh, **live server-side Auth re-read**, disabled rejection, revocation. Claims assigned only by trusted backend; `users.roles` super_admin; moderation can't change role/`isAdmin`; **no repeated bootstrap; no owner permission change.**
- **Firestore rules:** deployed; role map; backend-only `adminAuditLogs`,`reports`,`notificationOutbox`,`notificationDeliveries`,`bookingAdminActions`,`apiIdempotency`,`notifications` create,`publicProfiles` write; staff-scoped reads; `staffRole` not client-writable; non-staff `403`; verified with real tokens; **mobile-compatible.**
- **Mobile app:** `1.0.3+9` Closed testing - Alpha unchanged; uses Firestore + `publicProfiles`, no admin control plane; **notifications read/mark-only**, creation backend-only; booking idempotent uuid v5; see findings above. (Not rebuilt/retested on device in this step.)
- **Notifications no duplicates:** in-app vs push distinguished; idempotent outbox; verified live no-duplicate + 14 outbox tests. **Admin broadcasts** enqueue all + immediate first 10 + cron drains rest (cron recommended, not created).
- **Preserved production data:** no real customer/booking/review/report modified; no production data deleted; no owner/admin permission changed; append-only audit only appended (QA entries reference removed QA ids).

### PASS / FAIL / BLOCKED / NOT TESTED summary
- **PASS:** all admin mutations (QA) + DB state + audit; notification no-duplicate; report creation+resolution (after 1a fix); suspension/restoration; provider verification; service approval/unpublish; booking resolution; restricted role assign+revoke; owner preserved; 102/102; outbox retry/failure 14/14; Blaze+billing; no-duplicate integration; mobile compatibility.
- **FAIL:** `POST /v1/reports` 500 `FAILED_PRECONDITION` (missing composite index) — **fixed + re-tested PASS** (1a).
- **BLOCKED:** production cron creation (needs owner + worker-secret handling; cannot read secret; no production scheduling mutation performed); website remote push; Play **production**; reading trial **end date** from Firebase UI; actual FCM device push (no QA device token); Cloud Functions deployment (intentionally not; no need).
- **NOT TESTED:** live prod **review moderation** on a QA review (can't provision QA review safely; automated PASS); actual device push receipt; mobile on-device retest; `cloudfunctions.googleapis.com` enablement (no `gcloud`; not required); exact `cloudbuild`/`run`/`artifactregistry` permissions (not deploying CF).

### Remaining owner action
- **Scheduling:** optionally create cPanel Cron Jobs job (above) with env/secret handled out-of-band; verify first run + `notificationOutbox` draining; **no secret in Git/public/logs.** (Not performed; not a blocker for current inline delivery.)
- **Confirm trial end date** in Google Cloud Billing; optionally set budget.
- **Optional** mobile trusted-notification + `/v1/profile/sync` wiring (recommendation only; not applied; no duplicate).

---

## 2026-12-05 — Notification automation + mobile event integration

**Detailed deliverable:** `app/reports/release/SANGASO_NOTIFICATION_AND_MOBILE_INTEGRATION.md`.
- **Priority 1 (worker):** `dist/worker-cli.js` inspected; `* * * * *`, `SANGASO_WORKER_BATCH` 1..200 default 50; `SANGASO_FB_SA_PATH`,`SANGASO_FIREBASE_PROJECT_ID`,`NODE_ENV`,`SANGASO_WORKER_BATCH`,`LOG_LEVEL`; **no `.env`, no dotenv, Passenger env not inherited to cron (NOT VERIFIED), `SANGASO_WORKER_SECRET` only HTTP + cannot read; no `.env`; no SSH**; cPanel Cron UI available + `No Cron Jobs`; **production cron NOT created; BLOCKED**; secure wrapper/external-worker recommended; **no secret in cron/Git/logs**; `processOutboxBatch` reused; retry/idempotency 14/14. No production customer notified. **Worker-cli live NOT TESTED.**
- **Priority 2 (mobile):** full booking+profile inspected; **A preferred; B fallback**; reuse `/v1/bookings`,`/v1/bookings/:id/status`,`notify-created`,`/v1/messages/:id/notify`,`/v1/reviews/:id/notify`,`/v1/profile/sync`; trusted backend re-reads/validates/participant + deterministic IDs + `Idempotency-Key` + no duplicate; **implemented additive `notify-created` + `/v1/profile/sync`**; **publicProfiles not client-writable; no CF; no second engine; preserve booking/cancel/chat/review**; **full Option A NOT applied; Flutter NOT TESTED (no SDK/dart; no device); not redeployed.**
- **Priority 3:** **no Cloud Functions; don't deploy `onNotificationCreated`/old `setUserClaims`/booking-message-review triggers/`adminApi`; cPanel authoritative; any CF needs specific event-trigger justification + shared idempotency; `syncPublicProfile`-only owner-approved option noted.**
- **Priority 4 (FCM):** **NOT TESTED**; QA plan; real registered test device token; in-app vs push distinguished; no claim on in-app/API-only.
- **Priority 5 (billing):** Blaze + $300; **trial expiry NOT TESTED; budgets 50/80/100% NOT configured (owner approval); alerts not hard caps; no paid/payment.**
- **Testing:** backend build PASS; 102/102; outbox 14/14; rules PASS; website PASS; **Flutter BLOCKED**. No production data deleted; no production customer notified; no repeated bootstrap; owner `super_admin` preserved.
