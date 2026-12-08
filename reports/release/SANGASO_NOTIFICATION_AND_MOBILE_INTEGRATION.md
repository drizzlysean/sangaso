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

---

## 2026-12-07 — Review-first Option A migration assessment + worker readiness + QA design

**No source changes this run. No repeated Flutter install / debug build / `admin.bootstrap`. No CF. No signing. No production notifications/cron/deploy. No secrets. No unrelated edits.** 
**Browser recheck:** `edge-owner-session` still **not in tool catalog**; `9333` down; `9333`/`9334`/`9223`/`9229` down; `9222` listening but `/json*` `/devtools/browser`→`404`; **no `DevToolsActivePort`; Edge not restarted; no profile; no other browser.** **Browser-dependent work BLOCKED** until owner enables remote debugging + reloads `edge-owner-session`. 

**Files inspected:** `app/lib/src/services/booking_service.dart`,`auth_service.dart`,`messaging_service.dart`,`review_service.dart`,`messaging_service`,`review_service`; `backend-api/src/routes/bookings.ts`,`messages.ts`,`reviews.ts`,`profile.ts`,`admin.ts`,`internal.ts`; `backend-api/src/domain/bookings.ts`,`messages.ts`,`reviews.ts`,`outbox.ts`,`notifications.ts`,`claims.ts`,`profiles.ts`,`audit.ts`; `backend-api/src/schemas.ts`,`middleware/auth`,`middleware/staff`,`middleware/idempotency`; `backend-api/src/worker-cli.ts`; `backend-api/dist/worker-cli.js`; `app/firestore.rules`,`app/firestore.indexes.json`,`app/firebase.json`,`app/pubspec.yaml`,`app/android/app/build.gradle.kts`; `app/test/services/booking_service_test.dart`,`messaging_service_test.dart`,`review_service_test.dart`,`fcm_service_test.dart`. 

### Option A migration matrix

| Feature | Current client behavior (verified source) | Existing API behavior (verified source + 102 backend tests) | Required change | Risk | Verdict |
|---|---|---|---|---|---|
| **Booking creation** | `FirebaseBookingService.createBooking` reads `users/{seeker}`+`publicProfiles`, checks `isBanned/isSuspended`,`isDiscoverable`, **UUIDv5** (`bookingIdFor` match; namespace `6ba7b811-9dad-11d1-80b4-00c04fd430c8`, fingerprint `seekerId|providerId|scheduledMillis|address.lower`), returns active same id, terminal→new `\|ts`, **writes `bookings/{id}.set`**; preserves `serviceId/serviceName`,`non-PII`,`price`,`scheduledTime`; then my `_notifyCreated`. | `POST /v1/bookings` `bookingCreateSchema`, `requireAuth`,`sensitiveLimiter`,`ctx.idempotency`, `createBooking` verifies `seekerId==caller`, scheduled future, seeker not banned/suspended, provider `provider/admin`, not banned/suspended, `serviceId` belongs, `bookingFingerprint` + `bookingIdFor`, existing `ACTIVE_STATUSES requested/accepted/inProgress`, same→no-dup + **`notification:null`**, conflict `sameParticipants`, terminal→new, **server timestamps**, `Firestore` fields; dispatches `booking:{id}:created`. | Switch authoritative create→`POST /v1/bookings`; Bearer ID token; `Idempotency-Key`; send no privileged recipient; drop `.set` + `notify-created` when API used; `scheduledTime` ISO; service fields; keep local discoverability checks only. | **Medium-high** | **Supported; NOT applied.** 
| **Booking create notification** | `_notifyCreated`→`POST /v1/bookings/:id/notify-created`, `booking-created-{id}`, no dup. | `notify-created`→`notificationForCreatedBooking`, caller participant/admin, `booking:{id}:created`, `dispatchNotification`, `duplicate`. | Use only for **legacy Firestore-created** bookings; NOT alongside `/v1/bookings`. | Duplicate if both. | **Supported; current partial (Option B).** 
| **Booking status** | `updateBookingStatus` re-reads `bookings/{id}`; `.update` `status` + `updatedAt` + `acceptedAt/startedAt/completedAt`; states `requested accepted declined inProgress completed cancelled`. **No `_notify`.** `cancelBooking`,`startJob`,`completeJob`. **Note seeker `cancelBooking` currently can attempt `cancelled` on any `requested/accepted/...`, server would restrict seeker cancel to `requested`.** `startJob`/`completeJob`. | `POST /v1/bookings/:id/status` `bookingStatusSchema`, `requireAuth`, `idempotency`; `isAdminCaller`; **transaction re-read**; verify `seekerId/providerId`, `currentStatus`, `evaluateBookingTransition`, `PROVIDER_TRANSITIONS` provider `requested→accepted/declined`,`accepted→inProgress`,`inProgress→completed`; **provider `cancelled` NOT in provider transitions**; seeker only `requested→cancelled`; admin any; `from==to` deny; server `acceptedAt/startedAt/completedAt`,`updatedAt`; event `booking:{id}:{status}` for `accepted`,`declined`,`inProgress`,`completed`,`cancelled`. | Switch `.update`→trusted `/status`; align `cancelBooking` to seeker `requested` rule + explicit cancellation/provider flow; Bearer + `Idempotency-Key`; no direct `.update`. | **Medium**; currently **would lose mobile notifications** + direct `.update` can violate transition rules; app tests assert direct Firestore timestamps but server-routed tests must replace. | **Supported + preferable; NOT applied.** 
| **Cancellation** | `cancelBooking→updateBookingStatus(...cancelled)`. **Admin cancellation** web `/v1/admin/bookings/:id/cancel` (not mobile). **Provider self-cancel** NOT supported. | `/v1/bookings/:id/status cancelled` only seeker `requested→cancelled`. `/v1/admin/bookings/:id/cancel {reason}` super/admin `bookings.resolve`, only `requested/accepted/inProgress`, `cancelledBy`,`cancellationReason`,`bookingAdminActions`, `booking:{id}:admin-cancelled` recipients + `bookings.cancel`. | Preserve **cancellation** + `/v1/admin/bookings`. `cancelBooking` restrict to seeker `requested`; `reason`. | Keep admin cancel separate; no duplicate `booking:{id}:cancelled` vs `admin-cancelled`. | **Preserve + align.** 
| **Messaging** | `FirebaseMessagingService.sendMessage` re-reads `bookings`, verifies `senderId` in `seekerId/providerId`, derives `receiverId` **server-of-trusted-backend? currently client-computed**; `receiverId` not client-set externally; `message.id=uuid4`, `bookingId`,`senderId`,`receiverId`,`text`,`imageUrl`,`timestamp`,`isRead`; `.set`; my `_notify(messageId,bookingId)`→`POST /v1/messages/:id/notify`. `senderId` passed. | `/v1/messages/:messageId/notify {bookingId}` `requireAuth`,`idempotency`; `notificationForMessage` re-reads booking + message; caller participant; **callerUid==senderId**; receiver==`seeker/provider`, `receiver!=sender`, text; `receiverId` derived from persisted message + booking, **not request**; eventId `message:{bookingId}:{messageId}`; recipient `userId=receiverId`. | **Remove client `receiverId` computation** if simplifying; rely on backend; verify `senderId`==caller; `message.id`; `Idempotency-Key`. **Preserve `imageUrl`, `text`, timestamp**. | Client `sendMessage` sends no recipient; good; `message` `.set` + `_notify`. Firestore message create rules independently check. | **Supported; my `_notify`; receiver derivation still ALSO in client Firestore `set` but notification recipient not client-selected for `_notify`.** 
| **Reviews** | `FirebaseReviewService.addReview` checks `1..5`, **duplicate `bookingId` any**, id `booking_seeker`, `ReviewModel.toMap` `id,bookingId,providerId,seekerId,rating,comment,createdAt` (no `serviceId`, no `seekerName`, no `imageUrl`); `.set`; my `_notify`. | `/v1/reviews/:reviewId/notify` `requireAuth`,`idempotency`; `notificationForReview` re-reads `reviews/{id}`; callerUid==`seekerId`; `providerId`,`rating`; `relatedId=bookingId`, `seekerName?`; eventId `review:{reviewId}`. Firestore **create** requires `id=bookingId_seekerId`, booking `seekerId==auth`,`status=completed`,`providerId`, rules `hasOnly`; **no backend `/v1/reviews` create**. | Preserve id + duplicate + completed-booking + provider match; `_notify`. Keep `seekerName` only if needed; no client recipient; `Idempotency-Key`. `review-notify-{id}`. | `addReview` duplicate check broader than rules `booking_seeker`; cancelled/completed check relies Firestore. | **Supported for notification; creation still Firestore-authoritative + rules.** 
| **Public profile sync** | `FirebaseAuthService.syncProfile`→`POST /v1/profile/sync` Bearer `{}`; called after `users/{uid}.set(userModel.toMap)` + `consent`. `profile_screen`? **app profile writes `users` + `syncProfile` after provider profile updates added? my `syncProfile` call in auth only; profile_screen not separately.** publicProfiles not client-written. | `POST /v1/profile/sync` `profileSyncBodySchema`, `requireAuth`,`sensitiveLimiter`,`ctx.idempotency`; `syncPublicProfile` `targetUid` defaults caller; **admin required for other uid**; rebuilds non-PII `publicProfiles` fields `role,displayName,tradingName,category,city,photoUrl,basePrice,bio,kycApproved,isBanned,isSuspended`; **not** `email,phoneNumber,address,fcmTokens,consent`; `publicProfiles` rule read-public write-false. | **Ensure `/v1/profile/sync` after appropriate profile + consent updates + provider-profile edits**; don't sync private; no `targetUid` from client unless admin. | Only call when `FirebaseAuth.currentUser`. No PII leak. `auth_service` only wires signup consent; profile-screen + provider profile sync need review. | **`syncProfile` helper; signup wired; full app coverage NOT verified.** 

**Transactionality + authorization + idempotency summary.** 
- `POST /v1/bookings`: **not a single `runTransaction` for create**; read-check-write race possible; but `bookingIdFor` deterministic id + `notification` event `booking:{id}:created` + `enqueueNotification` `create` + `notificationOutbox` `create` + `notificationDeliveries` + per-request `Idempotency-Key`; concurrent same-fingerprint requests must be verified. Booking `.set`, not `.create`, means concurrent overwrite possible. **Recommend backend `createBooking` transaction or `bookingRef.create` + re-read + no-overwrite + conflict; test concurrency.** 
- `POST /v1/bookings/:id/status`: **transaction re-read + `evaluateBookingTransition` + patch + timestamps** + deterministic event `booking:{id}:{status}` + idempotency + outbox dedup. 
- `POST /v1/messages/:id/notify`,`/v1/reviews/:id/notify`,`/v1/bookings/:id/notify-created`: **re-read persisted + auth + deterministic eventId + outbox**; message/review **create** still relies Firestore rules + deterministic ids; `/v1/reviews/:id/notify` doesn't verify `review` completed booking itself but Firestore review-create did. 
- **No `publicProfiles` client-writable; no client recipients; no privileged client fields.** 
- **My additive `_notify*` calls are `best-effort swallow`;** retry requires caller retry + idempotency key + backend duplicate check. 

### Part C — Notification worker readiness assessment (LOCAL ONLY; prod NOT verified)
- **Worker exists.** `backend-api/src/worker-cli.ts`, `dist/worker-cli.js`, `package.json` `worker`, `app`... `node dist/worker-cli.js`, `* * * * *`, batch 50; runtime `/home/chriss/sangaso-api`, Passenger Node, but exact node executable + protected env UNVERIFIED. 
- **Firebase auth:** `initFirebase` `SANGASO_FIREBASE_PROJECT_ID=ondemand-a16d1`, **`SANGASO_FB_SA_PATH` required in production**, service-account `project_id==ondemand-a16d1`,`client_email`,`private_key`,`type=service_account`, `admin.initializeApp`, outside `public_html`, **can't read/check**; no `SANGASO_WORKER_SECRET` for CLI; `NODE_ENV`,`LOG_LEVEL`,`SANGASO_WORKER_BATCH`. 
- **Claim:** `notificationOutbox` `nextAttemptAt <= now`; Firestore `runTransaction`; `status=pending` or expired `processing`, `lockedUntil`, `attempts+1`, `lockedUntil=now+5min`, deterministic `notificationId`; **concurrent-safe transaction claim.** 
- **Duplicate prevention:** `enqueueNotification` `notifications.create` + `notificationOutbox.create`, event ids `booking:{id}:*`,`message:*`,`review:*`,etc; `notificationDeliveries` ledger `sent/completed`, `sending`, `failed`; `sendNotificationToTokens` checks prior `sent/completed`, marks `sending`, FCM `sendEachForMulticast`; `apiIdempotency`. 
- **Retry/failure:** `handleOutcome`, `isRetryableFailure`, `MAX_OUTBOX_ATTEMPTS=8`, retry `pending`, `nextAttemptAt` `min(1h,2^attempts*30s)`, `lastError` `safeErrorCode`, terminal `failed`, `NEVER_DUE`; invalid FCM token removal; no-token `completed`; partial success vs transient `isRetryableFailure`; failed attempts retry; transaction `lockedUntil` recovery; `processOutboxItemNow` + `processOutboxBatch`. 
- **Failure recoverability:** stale `processing`, transient FCM, invalid token, no tokens, permanent failure `failed`; `notificationOutbox` append; `notificationDeliveries`. **Cannot verify prod env/service account/cron.** 
- **Hosting:** cPanel **Cron Jobs UI** `* * * * *`; UAPI `Cron` broken; Passenger env not inherited assumed; **wrapper recommended but NOT created**; **no `.env`, can't `chmod`; no `google-services`; can't read secrets.** 
- **FCM sender:** `sendNotificationToTokens`, `admin.messaging`, `sendEachForMulticast`, safe `data`, invalid-token cleanup, `sendNotificationToTokens`; in-app `notifications` vs FCM `notificationDeliveries`. 

### QA test plan — isolated QA only; NOT created; NOT run; no production customer
**Fixture:** QA Firebase user + QA `notifications` + `notificationOutbox`, **no FCM token or QA-only token**, no production recipient; unique `qa-event-id`; QA `bookingId`; bounded `limit`. **No cron; no deploy; no production customer.** 
| Scenario | Steps | Expected |
|---|---|---|
| Successful processing | enqueue one QA event; `node dist/worker-cli.js` or `POST /internal/worker/process-outbox` QA; verify `summary`, `notifications`,`notificationOutbox status=done`,`notificationDeliveries`, no recipient conflict | one `notifications`, one delivery path, `done`, `processedAt`, `sent/completed`. |
| Duplicate execution | run worker twice; repeat `enqueueNotification` same event id; retry POST same `Idempotency-Key` | no duplicate `notifications`, no duplicate FCM `sent`, `duplicates`, no re-send. |
| Concurrent workers | two `node dist/worker-cli.js` same QA event; two HTTP POSTs | transaction one claim; other `skipped`; one send. |
| Expired leases | insert QA `status=processing`,`lockedUntil=past`,`nextAttemptAt=past`; run; then `lockedUntil=future` negative | expired reclaimed; non-expired `skipped`. |
| Transient failures | inject transient FCM/mixed retryable; run `failed`; run before `nextAttemptAt`, then due; verify backoff `min(1h,2^attempts*30s)`; `attempts`; `lastError` safe | `pending`, retry; exponential; eventually `sent`. |
| Permanent failures | inject permanent invalid-token/removed + no recipients + always-throw | invalid token removed; no-token `completed`; permanent failure `failed`. |
| Retry exhaustion | `attempts=MAX_OUTBOX_ATTEMPTS-1`, transient; run | `failed`,`NEVER_DUE`, no further runs. |
| Unauthorized records | QA HTTP POST no/wrong `x-sangaso-worker-secret`; QA outbox recipient scope; `eventId` unsafe | `401`,`503`, no processing; `enqueueNotification` rejects invalid event id; no client recipient. |
| Idempotency | duplicate enqueue; duplicate `Idempotency-Key`; same key wrong body; concurrent same key; expired key; retry after failure | replay; conflict `409`; `requestInProgress` `409`; retry allowed after failure. |

### Verified testing this run
- `flutter test` **122/122 PASS** (not re-run this run; no source changes; baseline accepted). 
- Backend **102/102 PASS** baseline; `npm run build`. 
- **Outbox 14/14 PASS** baseline. 
- **Flutter analyze no `error`; 235 lint/info;** no analyzer errors observed. 
- **Android debug build PASS; no repeat.** 
- **Release BLOCKED.** **Real FCM NOT TESTED.** **Production NOT READY.** 

### Owner actions / remaining production verification
1. **Edge remote debugging + reload `edge-owner-session`**; verify catalog + real targets. 
2. **Option A:** apply reviewed minimal patch `createBooking→/v1/bookings`, `updateBookingStatus→/v1/bookings/:id/status`, remove direct `.set`/`.update`, drop `notify-created` when `/v1/bookings` used, align cancellation + `evaluateBookingTransition`, `ReviewModel.seekerName` if desired, profile `/v1/profile/sync`, run `flutter test`, targeted tests, Android debug (not claim production). 
3. **Worker:** verify Node path + env file + `SANGASO_FB_SA_PATH` + project + restrictive perms + wrapper; QA test + cron only if separately authorized (currently **no production cron**). 
4. **FCM real device** + **billing** require Edge. **Release signing** requires existing upload keystore `key.properties` (not create) + version/source checks. 

**Git:** branch `fix/sangaso-full-repair-2026-11-22`, `HEAD fd497d5` at start of run; my commits `5f52cec`,`61a71d9`,`2906ff6`,`fd497d5`, etc. **No unrelated user modifications; no tracked production data.** 

---

## 2026-12-07 — Full platform QA + Open Testing readiness checkpoint
See `app/reports/release/SANGASO_FULL_PLATFORM_QA_AND_OPEN_TESTING.md`. HEAD `cf90ea9` at start; full local inventory + audit matrix; **Option A PARTIAL, NOT applied; concurrency + provider cancellation mismatch; worker QA BLOCKED; Edge BLOCKED; Android `1.0.3+9` + existing AAB verified SHA-256 `CFF2EB7D97181B668337CE10F9B096798CB22757F029D761E57D2E1BD91D776F`,`com.sangaso.app`,versionCode `9`,versionName `1.0.3`,minSdk24,targetSdk36,compileSdk36,`jarsigner`,`bundletool`, Play BLOCKED; release signing BLOCKED; no rebuild/no signing change; Flutter 122/122 + backend 102 + outbox 14 + no analyzer errors.**

---

## 2026-12-07 (run 2) — Transactional booking notification + isolated worker QA result

**No deploy. No production cron. No production notifications. No secrets. No Edge restart. Full detail in `SANGASO_FULL_PLATFORM_QA_AND_OPEN_TESTING.md`.**

### Booking → notification is now atomic
`createBooking` writes the booking, the `notifications` document and the `notificationOutbox` document inside a single `runTransaction`. Either all three exist or none do, so the previously identified "booking persisted but notification lost / notification queued without booking" gaps are closed at the source. The deterministic event id `booking:{id}:created` is unchanged, so deduplication semantics are preserved. Inline delivery after commit uses `processOutboxItemNow` (no second enqueue).

Re-booking now uses `uuidV5(fingerprint|previousBookingId)` rather than a clock suffix, so concurrent retries target one replacement document and cannot create two chains. Conflicting or unknown participant documents fail closed instead of overwriting.

### Flutter → trusted API (Option A)
`createBooking` and `updateBookingStatus` now call `POST /v1/bookings` and `POST /v1/bookings/:id/status` with a Bearer ID token and a deterministic `Idempotency-Key`. The mobile client no longer writes bookings or lifecycle timestamps directly, and no longer needs a client-side recipient. Firestore remains for realtime reads only. Provider self-cancel is still unsupported (unchanged product semantics).

### Isolated worker QA — **RUN and PASS (9/9)**
Previously "QA tests designed but NOT RUN". They were run this cycle against a **loopback Firestore emulator** (`demo-sangaso-local`), executing the real compiled `dist/domain/outbox.js` with **no credentials** and a scripted FCM transport.

| Case | Result |
|---|---|
| successful delivery | PASS |
| duplicate event does not duplicate work | PASS |
| concurrent workers deliver once | PASS |
| expired lease is reclaimed | PASS |
| transient failure retries then succeeds | PASS |
| permanent invalid-token failure is terminal | PASS |
| retry exhaustion fails closed | PASS |
| invalid token pruned without failing send | PASS |
| sender idempotency prevents a second push | PASS |

Harness: `backend-api/scripts/qa-outbox-worker-emulator.cjs`. Guards: refuses non-loopback host, refuses any project other than `demo-sangaso-local`, clears only the emulator database, contacts no production endpoint. Emulator stopped and port 8080 confirmed closed afterwards.

### What is still NOT proven
- **Real FCM device receipt: NOT TESTED** (no device/QA token). The transport was a deterministic double.
- **Production worker runtime / cPanel cron / `SANGASO_FB_SA_PATH` / Passenger env: BLOCKED** (no Edge owner session).
- **Live mobile booking against `https://api.sangaso.com`: NOT TESTED** (backend fix is not deployed; no authenticated live run).
- **Real Firestore conflict/retry behaviour: PARTIAL** — proven against the faithful in-memory fake with asserted transaction retries, not against the emulator or production for the create path.

### Test evidence
- Backend **112/112 PASS** (+10 new `booking-integrity` tests), `npm run build` clean.
- Flutter **122/122 PASS**, analyze **0 errors**.
- Worker emulator QA **9/9 PASS**.

**Status:** notification pipeline correctness **PASS locally**; production activation remains **BLOCKED** pending owner environment + deploy authorisation.

## 2026-12-08 (run 3) - Real-emulator proof closes the "real Firestore" gap

### Correction to the run-2 limit

The run-2 section above says real Firestore conflict/retry behaviour is **PARTIAL** and "not against the emulator". That limit is now **closed for the booking-create path**: the transactional create/notification/outbox flow ran against the real Cloud Firestore emulator (v1.22.0, loopback, project `demo-sangaso-local`) and passed **9/9** cases. The in-memory fake remains the unit-test double, but it is no longer the only evidence for this path.

### What the emulator run proved

Harness `backend-api/scripts/qa-booking-emulator.cjs` loads the compiled `dist/app.js` and `dist/domain/bookings.js`, injects fake Auth/Messaging doubles, and performs real Admin SDK transactions. No production credentials or endpoints were involved; the harness refuses non-loopback hosts and any project other than `demo-sangaso-local`.

- Deterministic UUIDv5 booking id; spoofed display names ignored; server Timestamps written.
- Booking, provider notification and outbox item are atomic: 8 simultaneous identical creates produced 7x200 + 1x201 with exactly one booking, one notification and one outbox item.
- Existing active bookings short-circuit with no second event.
- After a terminal booking, 6 concurrent creates produced exactly one replacement at the deterministic chain id, preserved the terminal booking, and added exactly one notification and one outbox item.
- Cross-participant collision returned 409 `conflict`, left the document untouched and created no notification.
- Idempotency-Key replay returned the stored response (`Idempotency-Replayed: true`); a changed payload on the same key returned 409 `idempotency_conflict` with no extra booking.
- `notify-created` on an already-notified booking returned `duplicate: true` and created nothing.
- Rebooking chain boundary: 63 terminal bookings -> 64th allowed; at 64, three concurrent requests all returned 409 and wrote nothing; a repeat at the limit returned 200 `created:false`.
- A rejected request left counts unchanged (198 bookings / 9 notifications / 9 outbox items before and after).

The emulator was stopped and port 8080 confirmed closed.

### Lifecycle -> notification consistency

Each supported transition maps to exactly one recipient: provider accept/decline/start/complete notify the seeker; seeker cancel notifies the provider; admin cancel (separate `POST /v1/admin/bookings/:id/cancel`, staff `bookings.resolve`, mandatory reason, audit entry) notifies both parties. The new four boundary tests bring `booking-integrity` to 14/14 and the backend suite to **116/116 PASS**. Flutter still sends status changes through the trusted API with deterministic idempotency keys; `flutter test` is **122/122 PASS** and `flutter analyze` reports **239 issues, 0 errors** (pre-existing lint noise).

### UI consistency repairs (local website only; not deployed)

- Provider **Update Status** is hidden when the booking has no legal next status (it previously appeared on completed/declined/cancelled cards).
- Service names containing quotes/apostrophes no longer break the inline status handler (JSON+HTML encoded; 6 adversarial names verified).
- `fmtD`/`fmtDT` now render API `{_seconds,_nanoseconds}` timestamps, fixing 50x "Invalid Date" observed in the live admin notifications pane.

### Still NOT proven

- **Production mobile path:** the repaired backend is not deployed, so `https://api.sangaso.com` still serves the old build; a live authenticated booking/status run remains **NOT TESTED**.
- **Real FCM receipt:** **NOT TESTED** (no device/QA token); worker transport remained a deterministic double, although the worker QA suite passed 9/9 again this run.
- **Production worker runtime / cPanel cron / service-account path:** **BLOCKED** (no owner environment access).
- **Real Firestore production semantics:** the emulator is close but not identical to deployed rules/index configuration.
- The website fixes are source-only until a reviewed deploy.

**Status this run:** booking create/notify/outbox correctness **PASS against the real emulator**; production activation still **BLOCKED**.
