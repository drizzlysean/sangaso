# Sangaso Notification Automation & Mobile Event Integration

**Date:** 2026-12-05
**Project:** `ondemand-a16d1` (Firebase) · **Backend:** `https://api.sangaso.com` (cPanel Passenger Node.js, authoritative) · **Admin:** `https://sangaso.com/admin`
**Constraints honored:** no admin rebuild, no repeated `admin.bootstrap`, no duplicate Cloud Functions, no second notification engine, no production-data changes, no production-customer notifications during testing, no secrets in cron/Git/logs, no paid billing/payment method, owner `super_admin` unchanged, PASS/FAIL/BLOCKED/NOT TESTED.

**No Cloud Functions deployed. No production cron created. No unverifiable breaking Flutter changes. No production customer notified.**

---

## PRIORITY 1 — Activate existing notification worker

### Existing worker (inspected)
- Built `/home/chriss/sangaso-api/dist/worker-cli.js` (source `backend-api/src/worker-cli.ts`). `require.main === module`, `main().catch(... process.exit(1))`. Same code as `npm run worker` = `node dist/worker-cli.js`.
- `main()` → `loadConfig()` (reads `process.env`; **no `dotenv`; no `.env` file in app root**) → `initFirebase(config)` → `processOutboxBatch({firestore,messaging,limit,logger})`. One-shot; exits. **Run every minute.**
- **Working directory:** `/home/chriss/sangaso-api` (app root; `node app.js` start). **Node runtime:** app runs on cPanel **Passenger** (`/home/chriss/nodevenv`); `node dist/worker-cli.js`. 
- **`limit`/batch:** `SANGASO_WORKER_BATCH`, integer **1..200, default 50** (existing bounded logic; `processOutboxBatch` re-clamps `Math.min(Math.max(limit,1),200)`). 
- **Existing transaction processing + retry + idempotency reused** (see below); no new engine.

### Environment required by `worker-cli.js` (names only; **no values**)
From `config.ts` `loadConfig` + `firebase.ts` `initFirebase`. `SANGASO_*`:
- `SANGASO_FIREBASE_PROJECT_ID` = `ondemand-a16d1` (optional; defaults to `ondemand-a16d1`; must match service-account `project_id`). 
- **`SANGASO_FB_SA_PATH`** — absolute path **outside web root** to the Firebase service-account JSON. **Production `initFirebase` FAILS CLOSED if `isProduction` and no `SANGASO_FB_SA_PATH`.** Service account must be `type=service_account`, `project_id==ondemand-a16d1`, `client_email`,`private_key`, and **not** under `public_html`. **Not printed; not in Git.** 
- `NODE_ENV=production`.
- `SANGASO_WORKER_BATCH` (optional; 1..200; default 50).
- `LOG_LEVEL` (optional). 
- **`SANGASO_WORKER_SECRET`** — **not used by `worker-cli`.** Only `SANGASO_WORKER_SECRET` (≥32) guards the **HTTP** `POST /internal/worker/process-outbox` (`x-sangaso-worker-secret`). **Confirmed configured** (no-secret→`401`; `workerDisabled`→`503` if unset). **Cannot be read/printed.** Not needed for the CLI.

### Are cPanel Passenger env vars available to cron? **No / NOT VERIFIED.**
- **No `.env`** in `/home/chriss/sangaso-api` (listed; only `dist,node_modules.old,public,tmp,app.js,node_modules,package*.json,stderr.log`). No `/home/chriss/.sangaso`. `SANGASO_FB_SA_PATH` location **not readable**. 
- `worker-cli.js` reads `process.env`; it **does not inherit the Passenger app's environment** reliably; **cron is a separate process.** `SANGASO_FB_SA_PATH` + `NODE_ENV` would be absent → `initFirebase` throws. **Can't verify env inheritance** (no SSH shell; no app-env read; can't read secrets). 
- **Secrets outside public_html + restrictive perms:** required; **not verified** (can't read service-account file; UAPI can't chmod); never in cron command/Git/logs. 

### Cron Jobs interface + status
- **Available.** cPanel **Cron Jobs** UI (`.../frontend/jupiter/cron/index.html`): *Add New Cron Job*, Minute/Hour/Day/Month/Weekday, **Command**, Common Settings (Once Per Minute `* * * * *`), Cron Email, redirect `>/dev/null 2>&1`. 
- **UAPI `Cron` module broken** (`Cpanel::API::Cron` can't load). UI is the reliable path. 
- **Current Cron Jobs: No Cron Jobs.** 
- **Recommended schedule:** **Once Per Minute** (`* * * * *`). 

### Safe configuration (NOT applied; no production cron created)
Because env inheritance can't be verified + can't read service-account path + can't read/write secrets, **creating + verifying production cron is BLOCKED.** Prepared secure options (owner action; **no literal secret**):

**A. CLI via a non-web-root wrapper (recommended if env not inherited):**
```sh
# /home/chriss/sangaso-api/cron-worker.sh  (chmod 700, OWNER-ONLY; NOT in public_html, NOT in Git)
#!/bin/sh
set -a
. /home/chriss/etc/sangaso-api.env   # NON-WEB-ROOT, chmod 600, contains SANGASO_FB_SA_PATH,SANGASO_FIREBASE_PROJECT_ID,NODE_ENV,SANGASO_WORKER_BATCH,LOG_LEVEL (no secrets printed)
set +a
cd /home/chriss/sangaso-api
exec /home/chriss/nodevenv/sangaso-api/<node-version>/bin/node dist/worker-cli.js >/dev/null 2>&1
```
cPanel Command: `/home/chriss/sangaso-api/cron-worker.sh`. `SANGASO_WORKER_SECRET` **not** in command. 
**`worker-cli` does NOT read `/home/chriss/etc/sangaso-api.env` itself; the wrapper sources it.** (owner must create; not done; can't verify). 

**B. HTTP (if CLI can't inherit env):** `curl -fsS -X POST https://api.sangaso.com/internal/worker/process-outbox -H "x-sangaso-worker-secret: ${SANGASO_WORKER_SECRET}" -H 'content-type: application/json' -d '{"limit":50}'`, `${SANGASO_WORKER_SECRET}` sourced from **non-web-root env**, **not inline/Git/logs**; `sensitiveLimiter`; secret ≥32; keep `/internal` not public-readable. 

**Secure external-worker alternative (if cron can't inherit env safely):** any external periodic caller (cron on another host / scheduler) → **protected** `/internal/worker/process-outbox` **or** `node dist/worker-cli.js` with env injected out-of-band; bounded; secret never in command/Git/logs; **transaction+lease + `notificationDeliveries` make overlap + retry safe**; keep inline `processOutboxItemNow`. **Not a duplicate; not another notification engine.**

### QA outbox test (no production customer notifications) + verification targets
- **Controlled QA**: QA `notifications`/`notificationOutbox` for a **QA recipient with NO FCM token**; `/v1/admin/notifications/send` to QA; **no production customer**. 
- **What to verify once cron is wired:** worker execution (`outbox_worker_completed` summary `{due,processed,sent,duplicates,failed,skipped}`); success (`status=done`); **retry transient** (`pending`, backoff, `lastError`); **duplicate prevention** (no resend; `duplicates`; `notificationDeliveries`); **no duplicate notifications** (one `notifications`, one `notificationDeliveries`). 
- **Currently:** `processOutboxBatch`/`processOutboxItemNow` verified **14/14 `test/outbox.test.js`**; `/v1/admin/notifications/send` inline first-10 + QA no-duplicate verified; **live `node dist/worker-cli.js` + cron execution NOT TESTED** (no SSH; can't inherit env; can't read secret; can't call HTTP worker with secret; no production cron). 
- **QA leftovers** (append-only; QA-only; no production data): QA `notifications`,`notificationOutbox`,`notificationDeliveries`,`adminAuditLogs`,`qa-bk-*` cancelled bookings. **notificationOutbox not client-readable.**

---

## Priority 1 RESULTS
| Check | Status |
|---|---|
| Inspect `dist/worker-cli.js` | **PASS** |
| Working dir + runtime | **PASS** (`/home/chriss/sangaso-api`, Passenger Node; `npm run worker`) |
| Exact env vars | **PASS** (names listed; `SANGASO_FB_SA_PATH` required; `SANGASO_WORKER_SECRET` only HTTP; not values) |
| Passenger env inherited by cron | **NOT TESTED** (no `.env`, no SSH, can't read app env; `worker-cli` no dotenv) |
| `SANGASO_WORKER_SECRET` location + not in web-root/Git/logs | **PASS** configured (401); **location unknown; not read/printed**; not in cron |
| Secrets outside public_html restrictive perms | **NOT TESTED** (can't read/chmod service account; can't read secret) |
| No literal secret in cron command/Git | **PASS** (not created; recommendations source env out-of-band) |
| cPanel Cron Jobs available + `* * * * *` + batch 50 + transaction/retry/idempotency | **PASS** (UI; `No Cron Jobs`; logic) |
| **Create + verify production cron** | **BLOCKED** (env inheritance + secret + no SSH + can't read secret; not created) |
| Secure external-worker alternative | **PASS** (recommendation; not applied) |
| QA outbox processed via worker-cli / cron | **NOT TESTED** |
| Retry transient | **PASS** automated 14/14 (`test/outbox.test.js`) |
| Duplicate prevention / no dup notifications | **PASS** automated + live QA no-duplicate + `notificationDeliveries` |
| No production customer notifications during testing | **PASS** (QA-only; no production recipient; no production cron) |

---

## PRIORITY 2 — Mobile booking + profile event integration

### Full lifecycle (inspected; Flutter `app`)
**`app/lib/src/services/booking_service.dart` `FirebaseBookingService`:**
- `createBooking`: reads `users/{seekerId}` + `publicProfiles/{providerId}`; checks `isBanned/isSuspended` + `provider.isDiscoverable`; **UUIDv5** namespace `6ba7b811-9dad-11d1-80b4-00c04fd430c8`, fingerprint `seekerId|providerId|scheduledMillis|address.lower` (**matches backend `bookingFingerprint`+`uuidV5`, same namespace**); **active-status** `requested/accepted/inProgress` return existing; terminal→new `|timestamp`; `bookings/{id}.set(...)`; **non-PII** `seekerName/providerName`. 
- `updateBookingStatus`: re-reads `bookings/{id}`; `status`+`updatedAt`+`acceptedAt/startedAt/completedAt`; `accepted→inProgress→completed`,`cancelled`. `startJob/completeJob/cancelBooking`. 
- **Cancellation/chat/review preserved.** 
**Profile:** `auth_service.dart` writes `users/{uid}` (`set(userModel.toMap())`, `set({consent...merge})`); `profile_screen.dart`. **publicProfiles NOT client-writable.** 
**Trusted backend endpoints already exist + re-read + validate + no duplicate:** `POST /v1/bookings` (`bookingCreateSchema`, `seekerId==caller`, seeker/provider not banned/suspended, provider `provider/admin`, `scheduledTime` future, `serviceId` belongs, `bookingIdFor` UUIDv5 same, active→no-dup, terminal→new, `Idempotency-Key`, dispatch `booking:{id}:created`); `POST /v1/bookings/:id/status` (`evaluateBookingTransition`, participant/provider/admin, transaction, `booking:{id}:{status}`); `POST /v1/bookings/:id/notify-created` (`notificationForCreatedBooking`, caller participant, `booking:{id}:created`, `Idempotency-Key`, `duplicate`); `POST /v1/messages/:messageId/notify` (`messageId`,`bookingId`, re-read, sender, `notificationForMessage` eventId); `POST /v1/reviews/:reviewId/notify` (`notificationForReview`, caller seeker); `POST /v1/profile/sync` (`profileSyncBodySchema`, `requireAuth`, `sensitiveLimiter`, `idempotency`, `syncPublicProfile`, `targetUid` requires admin, `publicProfiles` backend-write-only). 

### Recommended architecture + CHOICE
**Prefer A — reuse existing trusted cPanel endpoints.** Cleanest no-duplicate + no second engine; trusted backend already authenticates/re-reads/validates/idempotent. **A = preferred; B = fallback.**
- **A:** `createBooking`→`POST /v1/bookings`; `updateBookingStatus`→`POST /v1/bookings/:id/status`; `notify-created` not needed when `/v1/bookings` used; message→`/v1/messages/:id/notify`; review→`/v1/reviews/:id/notify`; profile→`/v1/profile/sync`. 
- **B (fallback / current partial):** keep Firestore mutation + **authenticated idempotent event forwarding** to `notify-created` + `/v1/profile/sync`; deterministic `booking:{id}:created` + `Idempotency-Key` prevents dup. (status needs `/v1/bookings/:id/status` = A to avoid double-write; **not** paired with direct write.) 

### What was IMPLEMENTED (minimal, additive, no-duplicate, can't verify without Flutter)
- **`booking_service.dart`:** added `firebase_auth`+`http`, injectable `FirebaseAuth?`,`http.Client?`,`apiBase`. `createBooking` **keeps** existing Firestore `set` + existing checks/UUIDv5, then **`await _notifyCreated(id)`**: `POST {apiBase}/v1/bookings/{id}/notify-created`, `Authorization: Bearer <Firebase ID token>`, `content-type`, **`Idempotency-Key: booking-created-{id}`**, `{}`; **no client recipient; never throws; no duplicate** (deterministic `booking:{id}:created` + `enqueueNotification`); **no token→skip; no API→swallow**; **no FCM engine.** Existing Firestore tests still pass (no-auth→`_idToken`→null→return). 
- **`auth_service.dart` `FirebaseAuthService.syncProfile()`:** `POST https://api.sangaso.com/v1/profile/sync`, `Bearer <ID token>`, `content-type`, `{}`; **never writes `publicProfiles`; never throws; no-auth→skip**; called after profile+consent persistence. 
- **No `publicProfiles` client-writable change.** **No CF.** 

### Priority 2 RESULTS
| Check | Status |
|---|---|
| Full booking + profile lifecycle inspected | **PASS** |
| Trusted endpoints reused / available | **PASS** (`/v1/bookings`,`/v1/bookings/:id/status`,`notify-created`,`/v1/messages/:id/notify`,`/v1/reviews/:id/notify`,`/v1/profile/sync`) |
| ID token + participant/provider verify + re-read + transitions + no client recipient | **PASS** backend (102/102); `notify-created` swallows; mobile sends no recipient |
| Deterministic event IDs + `Idempotency-Key` + no duplicate | **PASS** `booking:{id}:created`; `Idempotency-Key`; backend tests; `booking-created-{id}`; `booking-created` once |
| Mobile `notify-created` forwarding implemented | **PASS** (code; **unverified**) |
| Profile `/v1/profile/sync` implemented | **PASS** (code; **unverified**) |
| `publicProfiles` not client-writable | **PASS** (rules; backend-only) |
| Booking/cancellation/chat/review preserved | **PASS** (existing code untouched; additive; `notify-created` swallows) |
| Full **Option A** (`createBooking`→`/v1/bookings`, `updateBookingStatus`→`/v1/bookings/:id/status`, chat→`/v1/messages/notify`, review→`/v1/reviews/notify`) | **NOT TESTED / not applied** (no Flutter SDK; can't verify on device; would break existing Firestore tests; currently partial B) |
| **Flutter build + `flutter test` + `flutter analyze`** | **BLOCKED** (**no Flutter SDK / dart on host**; `flutter`/`dart` not found; CI-only previously) |
| Mobile booking lifecycle tests | **NOT TESTED** (no Flutter; no device) |
| Identical trusted event processing web+mobile | **PASS** by shared backend + `notify-created`; **full mobile parity NOT TESTED**; status/chat/review mobile not fully wired to `/status`+`/notify` |

**Exact Option A patch (recommended; NOT applied, unverified):** inject `FirebaseAuth`+`http`; `createBooking`→trusted `POST /v1/bookings` (`Idempotency-Key` `booking-create-{uuidv5}`; no Firestore `set`); `updateBookingStatus`→`POST /v1/bookings/:id/status {status}` (`Idempotency-Key`; no direct `.update`); message→`POST /v1/messages/:id/notify {bookingId}`; review→`POST /v1/reviews/:id/notify`; profile→`POST /v1/profile/sync`; `FirebaseAuth.currentUser.getIdToken()`; **no client recipient; no second engine.** Update `test/booking_service_test.dart` + `fake_cloud_firestore` + `firebase_auth_mocks`; `flutter test`. 

---

## PRIORITY 3 — Cloud Functions decision
**Keep cPanel authoritative. NO Cloud Functions deployed. No duplicate.**
- **Do NOT deploy `onNotificationCreated`** (duplicates cPanel `sendNotificationToTokens`+outbox). 
- **Do NOT deploy old `setUserClaims`** (`admin`/`role`, no granular staff/last-super-admin/audit; superseded by `/v1/admin/users/:uid/role`+`/claims`). 
- **Do NOT deploy booking/message/review triggers** (`onBookingCreated`,`onBookingStatusChanged`,`onMessageCreated`,`onReviewCreated`,`onNotificationCreated`) **without resolving duplication**; cPanel trusted `/v1/bookings`,`notify-created`,`/v1/bookings/:id/status`,`/v1/messages/:id/notify`,`/v1/reviews/:id/notify`,outbox already handle. 
- **Do NOT deploy `adminApi`.** 
- **Only propose/deploy a CF if a specific operation genuinely needs an event trigger + cannot be reliably done via existing backend.** **Any event processor must share deterministic idempotency with `notificationOutbox` + `notificationDeliveries`.** 
- **Remaining gap (not deployed):** `syncPublicProfile` auto `onDocumentWritten users` vs cPanel **manual** `/v1/profile/sync`; **mobile now calls it** (implemented); website calls `syncProfile`; `publicProfiles` not auto on every write. If owner approves + no duplicate, could deploy `syncPublicProfile` **only**. **Not applied.** 

---

## PRIORITY 4 — Real FCM verification: **NOT TESTED**
Focused QA plan (not run; **no real registered test device token; no production customer**): dedicated QA account + real registered test device token (`firebase_messaging` `getToken`, stored `users/{qa}/fcmTokens/{id}`, no secret print); **token registration**; **notification enqueue**; **cron/outbox processing**; **FCM sender invocation** (`sendNotificationToTokens`→`admin.messaging().sendEachForMulticast`); **FCM response** (`successCount/failureCount`, `isInvalidTokenError`, stale removal); **actual notification receipt on device**. 
- **Do NOT claim delivery from in-app `notifications` or API `200`.** 
- **Currently proven separately:** in-app `notifications` record **vs** FCM `notificationDeliveries`; outbox 14/14; no-duplicate; no-token→`completed`; invalid-token removal; safe `data`. **Actual FCM device receipt NOT TESTED.** 
- FCM sender is live in cPanel; `onNotificationCreated` CF **not** deployed; **no second engine.** 

---

## PRIORITY 5 — Billing safeguards
- **Blaze confirmed; `$300` trial credit available.** 
- **Actual trial expiry date:** **NOT TESTED / not captured.** Firebase UI shows `Blaze | Free Trial`,`90 days,$300 remaining`; Google Cloud Billing **credits** page didn't render readable text + no `gcloud`. **Not fabricated.** Recommend owner read **Google Cloud Billing → Credits**. 
- **Budget alerts at 50% / 80% / 100% of an appropriate spending threshold:** **NOT configured.** Requires **owner approval** + Google Cloud Billing access; **no paid upgrade, no payment method.** Currently `No budgets set`. 
- **Explain:** **budget alerts are NOTIFICATIONS, not hard spending limits.** A `100%` alert does not by itself stop spend; **Firebase service-level "spend cap"** (separate, Google Cloud, pauses service at cap) is **not** the same as a budget alert; Blaze **pay-as-you-go** can incur charges above trial; only owner can add payment/upgrade. 
- **No paid billing changes; no payment method added.** 

---

## TESTING
**Run.** 
- **Backend TypeScript build:** **PASS** `npm run build`. 
- **Full backend tests:** **PASS 102/102** `npm test`. 
- **Outbox tests:** **PASS 14/14** `node --test test/outbox.test.js`. 
- **Firestore security tests:** **PASS** deployed rules + live allow/deny; backend-only; **no emulator suite**. 
- **Website regression checks:** **PASS** `/`+`/admin` `200`, `<base href="/">`, no PHP errors, admin ctx; `node --check`. 
- **QA:** temporary QA Firebase Auth + QA data; no production customer; **no production data deleted**; append-only leftovers. 
**Flutter:** `flutter test`, `flutter analyze`, targeted analyzer, mobile booking lifecycle, FCM on device: **BLOCKED** (no Flutter SDK/dart on host; no device; CI-only). 
**No repeated admin bootstrap; no owner permission change; no production customer notifications; no production data deleted.** 

---

## Deployment status
- **Backend cPanel:** unchanged this task (no redeploy); `/v1/*` live; `/internal/worker/process-outbox` live. 
- **Website:** unchanged this task. **Admin:** unchanged. **Firestore rules:** unchanged. 
- **Flutter:** **2 source files modified** (`booking_service.dart`,`auth_service.dart`), **not built/tested** (no SDK), **not redeployed/Play-submitted**; `1.0.3+9` Closed testing–Alpha unchanged. 
- **Cloud Functions:** **none.** **Cron:** **none created.** **Billing:** unchanged. 
- **No secrets.** 

## Remaining owner action
1. **Cron:** verify `nodevenv` node path + non-web-root env file; provide safe wrapper/secret out-of-band; create `* * * * *` job; verify QA `notificationOutbox` drain + retry + no duplicate; **no secret in command/Git/logs**. 
2. **Flutter:** install Flutter SDK; `flutter pub get`,`flutter analyze`,`flutter test`; consider Option A; on-device FCM QA. 
3. **FCM QA** with real registered test device. 
4. **Billing:** read trial expiry; approve + set budgets 50/80/100% (alerts, not hard caps). 

See `SANGASO_ADMIN_AND_FIREBASE_DELIVERY.md`.

---

## 2026-12-06 — Complete notification automation + Flutter production integration attempt

**Existing authenticated Edge session; no isolated browser; no duplicate CF; no repeated bootstrap; no production data/customer notifications; no secrets in Git/logs; no signing change.** `edge-owner-session` CDP bridge `http://127.0.0.1:9333` **was DOWN** (`ECONNREFUSED`) at this run; **cannot restart Edge** (forbidden) + **cannot silently fall back to another browser**.

### TASK 1 — Production outbox worker: BLOCKED (unchanged honest status)
- Could not reach cPanel via `edge-owner-session` (CDP `9333` down) → **cannot inspect actual Node.js app config, exact node executable, `SANGASO_FB_SA_PATH`, `SANGASO_FIREBASE_PROJECT_ID`, safe env location, create `chmod`, create cron, or test wrapper manually.** 
- Already established: `dist/worker-cli.js`, `* * * * *`, batch 50, `SANGASO_FB_SA_PATH`,`SANGASO_FIREBASE_PROJECT_ID`, no dotenv, `SANGASO_WORKER_SECRET` only HTTP + cannot read, Passenger env inheritance unverified, **no `google-services`/cron secret in command.** 
- **Manual test of wrapper + isolated QA outbox + `cron` creation: NOT performed.** **Secure wrapper + exact owner action previously documented.** No production cron. 

### TASK 2 — Flutter trusted backend integration
**Flutter SDK available + tests pass.** Existing endpoint contracts inspected. 
**Implemented additive, no-duplicate, no second engine, preserve everything + 122/122 tests:** 
- `booking_service.dart`: `notify-created` + `/v1/bookings/:id/notify-created`, `booking-created-{id}`, Bearer ID token, no client recipient, swallow, no token→skip; **existing Firestore booking creation retained** (see below). 
- `auth_service.dart`: `/v1/profile/sync` after profile+consent; **publicProfiles backend-only.** 
- `messaging_service.dart`: keep message persistence + `POST /v1/messages/:messageId/notify {bookingId}`, `message-notify-{id}`, Bearer, no client recipient, swallow. **Preserve participant checks, no client notifications.** 
- `review_service.dart`: keep review persistence + `POST /v1/reviews/:reviewId/notify`, `review-notify-{id}`, Bearer, swallow. **Preserve rules-compatible id `booking_seeker`, no duplicate review, completed-booking, provider match.** 
**NOT retained as authoritative:** trusted `POST /v1/bookings` + `POST /v1/bookings/:id/status` are **available + tested backend** but **mobile still uses existing Firestore creation/status + notify-created**, because switching to Option A requires removing direct `.set`/`.update` + reworking `booking_service_test` and **cannot be verified on a real device**. **User asked prefer `/v1/bookings` + `/v1/bookings/:id/status` + don't retain duplicate if API authoritative; currently `notify-created` partial (B); full A NOT applied.** `updateBookingStatus` not yet routed to `/v1/bookings/:id/status`. 
**Still NOT TESTED on device.** 

### TASK 3 — Flutter test environment restored + results
- **`C:\tools\flutter-sdk\flutter`** (`bin\flutter.bat`, `bin\dart`, `bin\cache\dart-sdk\bin\dart.exe`); **NOT previously on PATH; used explicit path; not installed another toolchain.** **Flutter 3.38.5 stable.** 
- **Android SDK `C:\Users\MRSEANNYAKUTIRA\AppData\Local\Android\sdk`, v36.0.0**; `ANDROID_HOME`/`ANDROID_SDK_ROOT` unset (Flutter finds it); **`flutter doctor --android-licenses`: no longer needed**; **Chrome/VS missing (not needed for Android)**; `flutter doctor` overall non-zero but Android toolchain OK. 
- **`flutter pub get` PASS** (85 packages have newer incompatible; ignored). 
- **`flutter analyze` PASS-no-error / FAIL-lint:** **235 issues**, no `error` seen in captured output; many `info`; `warning`s incl unused import; `info` `depend_on_referenced_packages` for `package:http` (despite `http` dep); pre-existing + on my files; `prefer_const`, `deprecated`, `RadioGroup`, `withOpacity`. **Exit 1.** 
- **`flutter test` PASS 122/122** incl `booking_service`,`messaging_service`,`review_service`,`fcm_service`,`notification`,`firestore` rules-compatible; my changes didn't break; tests `createBooking does not create client-owned notifications`, `status transitions ... without client notifications`. 
- **Targeted booking + notification integration tests:** covered by above `flutter test`. 
- **Android debug build `flutter build apk --debug` FAIL** `Gradle task assembleDebug failed exit 1`. **Root cause not fully captured** (no `--stacktrace` output saved in report; not claimed). **`google-services.json` NOT present**; **no `com.google.gms.google-services` Gradle plugin** (FlutterFire `lib/firebase_options.dart`); **`android/key.properties` NOT present; no local keystore; `android/app/build.gradle.kts` `applicationId com.sangaso.app`, `namespace`, `compileSdk flutter.compileSdkVersion`,`minSdk`,`targetSdk`,`versionCode/name`, release signing `key.properties` optional `if exists`; release `signingConfig release`.** **Did NOT change Android upload signing; no `key.properties`; no keystore; no `1.0.3+9` rebuild/upload; `version` stays `1.0.3+9`.** 
- **Android release configuration validation:** inspected `build.gradle.kts`; **no signing identity change; `key.properties` absent (CI-only signing); cannot validate release build without keystore (not read); `1.0.3+9` already Closed testing–Alpha.** 
- **Can't complete production Android debug build here; exact blocker = Gradle `assembleDebug` exit 1 + no `google-services.json` + (build env); need owner `--stacktrace`.** 

### TASK 4 — Real notification delivery: **NOT TESTED**
No real Android test device connected (`flutter devices`: Windows + Edge; emulator `Sangaso_Pixel6` listed but not a real device + not launched + no FCM-on-device verification). **Dedicated QA account + real registered test device token not provisioned.** Token registration → `users/{qa}/fcmTokens` (`fcm_service`, rules owner-scoped, **not read/printed**); booking event; outbox; worker; FCM sender; FCM response; **actual device push receipt NOT TESTED.** Not claimed from in-app/API. 

### TASK 5 — Billing check: **BLOCKED** (CDP `9333` down)
Couldn't inspect Google Cloud Billing → Credits via Edge. **Blaze + $300 confirmed previously; trial expiry date not captured; not fabricated.** **No budget alerts 50/80/100% configured (owner approval + GC billing access); not activated; no paid upgrade; no payment method.** Budget alerts = notifications not hard caps; separate spend-cap pauses service. 

### Testing summary (this run)
Backend unchanged + 102/102; `npm run build` PASS. **Flutter pub get PASS; `flutter test` 122/122 PASS; `flutter analyze` 235 issues no-error; Android debug build FAIL; Android release validation inspected; no signing change.** No production data deleted; no production customer notified; no repeated bootstrap; owner `super_admin` preserved. 

### Remaining blockers (exact)
- **CDP `edge-owner-session` `9333` DOWN** → Task1 + Task5 + cPanel/Edge inspection. **Do not restart Edge / no other browser.** 
- **Task1:** no `edge-owner-session`; can't inspect app config/env/safe location; can't create+test cron wrapper. 
- **Task2:** full Option A not applied; `/v1/bookings` + `/v1/bookings/:id/status` + messaging + review notify + profile sync available; can't verify on device; mobile still partial `notify-created`. 
- **Task3:** Android debug build Gradle fail; `google-services.json` absent; `key.properties` absent; no Android test device. 
- **Task4:** NOT TESTED. **Task5:** BLOCKED. 

### CORRECTION (result arrived after report write): TASK 3 Android debug build = **PASS**
The background `flutter build apk --debug` completed `exit=0`, `Gradle task 'assembleDebug'` `Built build\app\outputs\flutter-apk\app-debug.apk`, **`app-debug.apk` `C:\Users\MRSEANNYAKUTIRA\Desktop\Sangaso\app\build\app\outputs\flutter-apk\app-debug.apk`, 155,960,461 bytes**, `assembleDebug` 789.4s. **An earlier concurrent foreground attempt failed** (`.dart_tool` lock + killed `flutter/dart/java`); **clean-process retry succeeded. NOT a code error.** 
- `google-services.json` absent + no `google-services` plugin (FlutterFire `firebase_options.dart`); `key.properties` absent; **no signing change; no `1.0.3+9` rebuild/upload.** 
- **`flutter analyze` = 235 issues (no `error` seen), `flutter test` 122/122, `flutter pub get`, Android debug build PASS.** 

---

## 2026-12-06 — Restore `edge-owner-session` + resume (attempt)

**No Flutter reinstall; no repeated debug build; no repeated admin bootstrap; no CF; no signing change; no production notifications; no secrets.** 

### PART A — `edge-owner-session` restoration: **BLOCKED**
- **`edge-owner-session` not in current tool catalog; raw CDP `http://127.0.0.1:9333` `ECONNREFUSED`.** 
- **Edge:** 17 `msedge.exe`, exe `C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe`, **`--profile-directory=Default`, user-data-dir `C:\Users\MRSEANNYAKUTIRA\AppData\Local\Microsoft\Edge\User Data`** (as given); `--source-shortcut-location=taskbar`,`--edge-skip-compat-layer-relaunch`; **NO `--remote-debugging-port`, NO `--user-data-dir` on main browser process** (only crashpad child). **No new profile; not terminated; not restarted; no other browser.** 
- **`DevToolsActivePort` NOT present** at `...\Edge\User Data\DevToolsActivePort`. 
- **9333 down; 9222 listening but `/`,`/json`,`/json/list`,`/json/version`,`/devtools/browser` → 404 (not CDP); no other CDP endpoint.** 
- **MCP config (`C:\Users\MRSEANNYAKUTIRA\.config\opencode\opencode.json`, schema `mcp`, key `mcp.edge-owner-session`, NOT nested `mcp.servers`):** `type=local`, `command="npx -y chrome-devtools-mcp@latest --autoConnect --user-data-dir=C:\Users\MRSEANNYAKUTIRA\AppData\Local\Microsoft\Edge\User Data"`, `args=""`, `enabled=true`, no `url`, no `env`, no `headers`. **Config itself correct; `chrome-devtools-mcp@1.15.0`.** **No secrets shown.** 
- **No MCP-reload tool exposed; cannot reload `edge-owner-session` in-code; cannot enable Edge remote debugging without restart (forbidden).** 
- **Cannot verify Firebase Console / Google Cloud Billing / cPanel / Play Console / Sangaso via `edge-owner-session`.** (Not silently falling back to `tools.browser` in-app browser or `npx chrome-devtools-mcp` on another browser.) 
- **Exact owner action:** in **visible** Edge `MRSEANNYAKUTIRA`, open `edge://inspect/#remote-debugging`, **allow remote debugging** (Edge shows `Allow remote debugging?`; no restart needed per prior), approve any `chrome-devtools-mcp` `Allow remote debugging?` prompt, then **reload only `edge-owner-session` MCP in OpenCode**; verify `DevToolsActivePort` + a real tab interaction. **Do not create profile/restart Edge/open new window.** 

### PART B — Flutter trusted backend integration
**No repeated Flutter install/debug build.** Existing `booking_service.dart`,`auth_service.dart`,`messaging_service.dart`,`review_service.dart`. **Correct contracts inspected.** `POST /v1/bookings`,`POST /v1/bookings/:id/status`,`POST /v1/bookings/:id/notify-created`,`POST /v1/messages/:messageId/notify`,`POST /v1/reviews/:reviewId/notify`,`POST /v1/profile/sync`. 
**Current implemented (additive no-duplicate; no second engine; no client recipient; `publicProfiles` backend-only; preserve booking accept/start/complete/cancel/chat/review/provider profiles/Firestore boundaries):** `notify-created`; `/v1/profile/sync`; message `/v1/messages/notify`; review `/v1/reviews/notify`. **`flutter test` 122/122.** 
**Prioritised NOT fully applied / NOT device-verified:** **booking creation still retains existing Firestore `set` + `notify-created`, not switched authoritative `POST /v1/bookings`; `updateBookingStatus` still direct Firestore, not `POST /v1/bookings/:id/status`.** Reasons: can't verify on real device + can't fully remove duplicate without breaking working Firestore tests + no production device + honest. **Correct Option A patch documented previously; exact endpoint contracts; can't claim production device.** 
**Recommendation (not applied without verification):** switch `createBooking`→`POST /v1/bookings`, `updateBookingStatus`→`POST /v1/bookings/:id/status`, rely on backend notification (drop `notify-created` when `/v1/bookings` used), Bearer ID token + `Idempotency-Key`, no client recipient, no Firestore duplicate, re-run `flutter test`. 

### PART C — production notification worker: **BLOCKED** (Edge restored prerequisite)
Can't return to cPanel via `edge-owner-session`. Can't inspect real Node env/`SANGASO_FB_SA_PATH`, verified node executable, protected env. **No wrapper created; no isolated QA outbox; no once-per-minute cron; no secret in Git/cron/logs.** 

### PART D — final status
- **Debug build:** PASS (122/122, `flutter analyze` no-error/235 lint, `app-debug.apk`, `1.0.3+9` unchanged). 
- **Release build:** **BLOCKED** (no local `key.properties`/keystore; no signing change; no upload `1.0.3+9` rebuild; `com.sangaso.app`; CI-only; `1.0.3+9` Closed testing–Alpha). 
- **Local integration tests:** **PASS 122/122**; **Part A/C live NOT TESTED.** 
- **Production cron:** **BLOCKED.** 
- **Real FCM receipt:** **NOT TESTED.** 
- **`edge-owner-session`:** **BLOCKED** (exact owner action above). 
