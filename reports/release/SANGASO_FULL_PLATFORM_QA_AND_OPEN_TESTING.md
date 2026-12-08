# Sangaso Full Platform QA & Open Testing Readiness

**Date:** 2026-12-07  
**Branch:** `fix/sangaso-full-repair-2026-11-22`  
**Starting HEAD:** `8198a9b` (audit checkpoint `cf90ea9`); this run adds **uncommitted** Flutter `booking_service.dart` + test changes, a new backend booking-integrity suite, and an isolated worker QA harness.  
**Scope:** full local platform audit, safe verification, booking/notification integration review, Android release readiness, Google Play Open Testing preparation.  
**Status:** **NOT READY for Open Testing.** Booking integrity + Flutter Option A + isolated worker QA are now **PASS locally**; live browser/production/deploy/signing/Play review remain unverified.  
**Verdicts:** **PASS / FAIL / PARTIAL / BLOCKED / NOT TESTED.** Defects **P0–P3.**  

> **Latest-run summary (2026-12-07, second run):** booking create is now transactional (booking + notification + outbox in one Firestore transaction), re-booking uses a deterministic chain id, and the full backend suite is **112/112 PASS** (10 new integrity tests incl. real conflict/retry). Flutter booking create/status now go through the trusted API (**122/122 PASS**, analyze 0 errors). The notification worker passed **9/9 isolated emulator cases**. Real device push, production worker env, website authenticated journeys, Play Console and signing remain **BLOCKED / NOT TESTED**. Full detail in the appended section *“2026-12-07 (run 2) — Booking integrity repair + Option A + isolated worker QA”*.

## Safeguards
No reset/clean/stash; no overwriting user work; no production data; no production customer notifications; no production cron; no deploy; no Cloud Functions; no repeated `admin.bootstrap`; no owner permission changes; no Flutter reinstall; no repeated debug APK build; no Android signing change; no keystore creation/replacement; no secret printing; no `1.0.3+9` rebuild; no Google Play publish; no paid changes. 

## Phase 1 checkpoint
- `app` git repo, branch `fix/sangaso-full-repair-2026-11-22`, `HEAD=cf90ea9`, tracked tree clean, **424 untracked** user + pre-existing QA artifacts preserved (`reports/qa`, `functions`, `local-test`, `.firebaserc`, `firebase-functions.local.json`, etc.). 
- `Sangaso WEBSITE` repo preserved; earlier `e33917a/c3b2750/fb13445...` history intact. 
- `backend-api` (inside app workspace? separate) **not a git repo**; authoritative cPanel backend source + 102/102 baseline. 
- `app/reports/release/SANGASO_NOTIFICATION_AND_MOBILE_INTEGRATION.md` read; latest `cf90ea9`. 

## Phase 2 inventory

### Website
**Tech:** cPanel `public_html`, `index.php`, `services.php`, `contact.php`, `privacy.php`, `terms.php`, `auth-action.php`, `delete-account.php`, `.htaccess`, Firebase compat `10.12.2`, `API_BASE=https://api.sangaso.com`. 
**Routes:** `$PAGE` `home/services/contact/terms/privacy/delete-account`; SPA panes; `/admin` `.htaccess` `RewriteRule ^admin$ index.php`, `/admin/`→`/admin`, `<base href="/">`. 
**Public:** home; explore services; providers; service details; contact; privacy; terms; auth-action; delete-account; legal. 
**Seeker SPA:** discover/search/filter; provider profile; book; my bookings; cancel; chat; notifications; review; account; profile. 
**Provider SPA:** provider dashboard; services add/edit/toggle; KYC; booking requests; accept/decline; start; complete; messaging; reviews; notifications; profile. 
**Admin (website primary):** `adm-dash`, `adm-svc`, `adm-prov`, `adm-kyc`, `adm-seekers`, `adm-bookings`, `adm-reviews`, `adm-reports`, `adm-notif`, `adm-team`, `adm-audit`; `/v1/admin/*`. 
**Controls:** nav/tabs; buttons; `onclick`; forms; `input/select/textarea`; modals; KYC reject; role select; notification; booking status; service toggle; review hide/restore; report resolve; team; user moderate; disabled; password reset; email; tokens; cancel; search/filter; pagination (check live); uploads (check live); mobile/desktop CSS. 
**Findings:** extensionless `/services`,`/contact`,`/privacy`,`/terms`,`/auth-action`,`/delete-account` → `404`, **but repository/website links use `.php` or `?page=`**; correct `.php` pages **PASS**; `/`,`/admin`,`/services.php`,`/contact.php`,`/privacy.php`,`/terms.php`,`/auth-action.php`,`/delete-account.php`,`?page=*`,`www` `?page=*` `200`, no PHP errors. **No PHP CLI on host**; PHP syntax relies on live rendering. 
**Security headers:** `X-Content-Type-Options`,`Referrer-Policy`,`X-Frame-Options`,`Permissions-Policy`,`CSP frame-ancestors...`, HSTS env, `Options -Indexes`, sensitive-file deny; `base-uri`,`object-src`,`form-action`. **No CSP full content/script policy change.** 

### Flutter
**Tech:** Flutter 3.38.5; `go_router`, Firebase Auth/Firestore/Storage/Messaging; `http`; `provider`. 
**Routes:** `/`,`/welcome`,`/login`,`/signup`,`/verify-email`,`/profile-setup`,`/admin`,`/access-denied`,`/home`,`/search`,`/bookings`,`/notifications`,`/profile`,`/service/:id`,`/provider/:id`,`/profile/edit`,`/services`,`/services/add`,`/services/edit/:id`,`/book/:providerId`,`/chat/:bookingId`,`/booking/:id`. 
**Auth:** splash; welcome; login; signup; verify; profile setup; banned/suspended; verified; admin guard; logout. 
**Seeker:** discover; search; filters; service details; provider profile; booking; confirmation; cancellation; bookings; chat; notifications; review; profile. 
**Provider:** provider home; services; add/edit; booking accept/decline; start/complete; chat; reviews; notifications; provider profile. 
**Provider cancellation:** **not silently supported;** `PROVIDER_TRANSITIONS` lacks `cancelled`; admin cancel separate. 
**Legacy `/admin` mobile screen exists** but gated `UserRole.admin`; **primary control plane website; not expanding mobile admin.** 
**Flutter legal links:** `www.sangaso.com/?page=terms`,`?page=privacy`,`?page=delete-account`. 
**FCM:** `fcm_service` owner-scoped token registration; no token printed. 

### Backend (cPanel authoritative)
**Trusted endpoints:** `/v1/bookings`,`/v1/bookings/:id/status`,`/v1/bookings/:id/notify-created`,`/v1/messages/:messageId/notify`,`/v1/reviews/:reviewId/notify`,`/v1/profile/sync`,`/v1/reports`,`/v1/admin/*`,`/v1/profile`,`/internal/worker/process-outbox`. 
**Admin granular roles:** `super_admin`,`admin`,`moderator`,`support`,`operations`, server permission map + audit + last-super-admin. 
**Booking statuses:** `requested`,`accepted`,`declined`,`inProgress`,`completed`,`cancelled`. 
**Booking create + status + cancel + review + message + notification** source verified. 
**No Cloud Functions.** 

## Phase 3 user journeys
| Area | Verified | Status | Notes |
|---|---|---|---|
| Public website pages + `/admin` + `/services` etc. read-only | PASS | pages `200`, no PHP errors |
| Public extensionless `.php` confusion | PASS | correct links `.php`/`?page=`; extensionless 404 not used |
| Flutter automated booking + messaging + review + notification + profile + FCM + admin tests | PASS 122/122 | accepted + no invalidation |
| Backend automated auth/admin/bookings/messages/reviews/notifications/outbox/idempotency + Firestore rules | PASS backend 102 + outbox 14 + rules | accepted + no invalidation |
| Booking creation live QA + cancel live QA + admin mutations live QA | PARTIAL/PASS | earlier QA; full real user both roles not repeated |
| Seeker live Firebase full journey | NOT TESTED live / PASS automated | no QA Firebase + Edge; no production records |
| Provider live full journey | NOT TESTED live / PASS automated | no QA provider + service + booking on device |
| Admin live + Super Admin live website | PASS core + mutation QA; full all controls NOT TESTED | owner `super_admin`; can't redo bootstrap; Edge currently blocked recheck |
| Availability | PARTIAL | inspect UI/source; no live provider QA |
| Reviews QA review create | NOT TESTED live prod; automated; Firestore rules require completed QA booking | no safe QA prod; automated |
| Real FCM device | NOT TESTED | no real test device + token; no production customer |

## Audit matrix (representative + all inventoried)
| Feature / control | Current implementation | Expected + actual | Status | Severity | Required change / evidence |
|---|---|---|---|---|---|
| Booking creation Flutter | Firestore `.set` + `notify-created`; my additive | must preserve no-dup + participant + server fields + event once; `/v1/bookings` supported | PARTIAL | P1 | implement Option A + concurrency tests |
| `createBooking` concurrency | read-check-`.set`; UUIDv5; active + terminal logic; no transaction | concurrent same-fingerprint can read absent + `.set` + race; cross-participant conflict inside read-check not atomic | FAIL (code-proven risk; runtime race NOT TESTED) | P1 | transaction or `create`; recheck `existing`; `bookingRef.create`; conflict; no overwrite; outbox atomic; test simultaneous/retry/duplicate/cross-participant/terminal |
| UUIDv5 + active + terminal + idempotency | Flutter + backend match; `bookingIdFor`; `ACTIVE_STATUSES`; `booking:{id}:created`; `Idempotency-Key` | preserve | PASS | P3 | regression after Option A |
| Booking status Flutter | direct `.update` `status`,`updatedAt`,`acceptedAt/startedAt/completedAt`; no notification | `/v1/bookings/:id/status`, server transitions + timestamps + event | NOT STARTED / PARTIAL | P1 | migrate; align tests; verify |
| `evaluateBookingTransition` | `from==to` deny; seeker `requested→cancelled`; provider `requested→accepted/declined`,`accepted→inProgress`,`inProgress→completed`; admin | compare Flutter `cancelBooking`,`startJob`,`completeJob`; accept/decline UI; provider cancel | PARTIAL | P1 | `cancelBooking` restrict `requested`; no provider `cancelled` unless authorized; preserve seeker/provider/admin |
| Seeker cancellation | `cancelBooking→cancelled` any `requested/accepted/inProgress` currently | server only `requested→cancelled`; admin cancellation separate `accepted/inProgress` | FAIL (compatibility if routed; currently direct Firestore may hit rules) | P1 | explicitly decide + test; don't silently change |
| Provider cancellation | no provider `cancelled` + Flutter `cancelBooking` may attempt | backend `PROVIDER_TRANSITIONS` no `cancelled`; `/v1/admin` + seeker only | BLOCKED / NOT TESTED | P1 | owner/product decision; add backend transition + notification only if approved + tests; preserve currently unsupported |
| Admin cancellation | `/v1/admin/bookings/:id/cancel` `bookingAdminActions` + `cancelledBy` + `reason` + `booking:{id}:admin-cancelled`, `bookings.resolve` | `requested/accepted/inProgress`; restricted admin | PASS | P2 | no duplicate event `booking:{id}:cancelled` |
| Messaging creation + `_notify` | Firestore message + `/v1/messages/:id/notify`, `message-notify-{id}` | persisted re-read + sender + receiver + participants + `message:{bookingId}:{id}` | PASS additive | P2 | full live QA; no client recipient; `imageUrl` etc. |
| Review creation + `_notify` | Firestore `booking_seeker`, no `seekerName`, `review-notify-{id}` | `review:{reviewId}` + author + provider + rating; completed + provider match | PASS additive | P2 | optional `seekerName`; full live QA; no duplicate |
| `/v1/profile/sync` | `syncProfile`, called after signup profile+consent; my `syncProfile` | non-PII `publicProfiles`; admin-only `targetUid`; no private data; `publicProfiles` backend-write-only | PARTIAL | P2 | ensure called after profile + consent + provider-profile updates; full app coverage |
| Notifications in-app vs FCM | `notifications`,`notificationOutbox`,`notificationDeliveries`; no CF duplicate; `sendNotificationToTokens` | no duplicate; safe data; in-app not push proof | PASS source + automated | P2 | real FCM |
| `syncPublicProfile` auto | manual `/v1/profile/sync`, mobile wired, website `syncProfile`; **no CF** | auto `onDocumentWritten users` not deployed | PARTIAL | P3 | not deploy CF; optional verified `syncPublicProfile`-only later |
| Admin + super_admin access | website claims + live Auth + permissions + Firestore + last-super-admin | owner `super_admin`; `adminAuditLogs`; restricted `users.roles`; no repeated bootstrap | PASS | P1 | live all-control retest when Edge; no owner change |
| Production runtime / cPanel / Firebase prod / Play Console | prior production deploy + Play closed testing verified; current prod recheck blocked | can't claim current live prod | BLOCKED | P1 | Edge restore |

## Phase 4 Option A findings
**NOT applied.** Currently **PARTIAL additive**. 
- **Booking create:** prefer `POST /v1/bookings`; avoid `.set` + `notify-created`; server authorization + UUIDv5 + active + terminal + `Idempotency-Key`; concurrency fix + outbox atomic. 
- **Booking status:** prefer `POST /v1/bookings/:id/status`; remove `.update`; preserve state names; server `evaluateBookingTransition`; provider `cancelled` explicitly resolve; no silent semantic change. 
- **Messaging:** preserve `_notify`; no duplicate; server recipient; `messageId`,`bookingId`; verify. 
- **Reviews:** preserve `_notify`; no duplicate `review-notify-{id}`; rules; verify. 
- **Profile:** verify `/v1/profile/sync`; no PII. 
**No code changes in this run.** 

## Phase 5 notification worker
**Architecture PASS (local).** `node dist/worker-cli.js`; `* * * * *`; batch **50**; `SANGASO_FB_SA_PATH`,`SANGASO_FIREBASE_PROJECT_ID`,`NODE_ENV`,`SANGASO_WORKER_BATCH`,`LOG_LEVEL`; protected `SANGASO_WORKER_SECRET` HTTP; transaction claim + `lockedUntil`; `MAX_OUTBOX_ATTEMPTS=8`; backoff; `notificationOutbox`,`notificationDeliveries`,`notifications`,`apiIdempotency`; invalid tokens; concurrent-safe + recoverable. 
**QA tests designed but NOT RUN.** **Production runtime/env/service account/cPanel cron BLOCKED.** **No QA Firebase/outbox/recipient verified.** 

## Phase 7 Android release readiness
| Check | Evidence | Status |
|---|---|---|
| Application ID | `com.sangaso.app` (Gradle + existing AAB) | PASS |
| Version name + code | `1.0.3+9`; AAB versionName `1.0.3`,versionCode `9` | PASS |
| Source version unchanged | no pubspec version change; no signing change; no rebuild | PASS |
| Debug build | `app-debug.apk`, verified earlier | PASS (not release) |
| Existing `1.0.3+9` AAB artifact | `app/artifacts/app-release-1.0.3+9.aab`, **47,040,971 bytes**, SHA-256 `CFF2EB7D97181B668337CE10F9B096798CB22757F029D761E57D2E1BD91D776F`, `bundletool validate`, `jarsigner verified` | PASS existing artifact; NOT rebuilt |
| Android SDK | `C:\Users\MRSEANNYAKUTIRA\AppData\Local\Android\sdk`, v36; `minSdk 24`,`targetSdk 36`,`compileSdk 36`,`applicationId`; Java 25 bundled `...\Android Studio\jbr`, `C:\tools\flutter-sdk\flutter`, no `java` in PATH | PASS inspection |
| Android permissions | `INTERNET`,`POST_NOTIFICATIONS`; no unnecessary dangerous perms | PASS inspection |
| Network security | no `network_security_config`; no `usesCleartextTraffic`; defaults secure; API `https://api.sangaso.com`; site `https://sangaso.com` | PASS inspection |
| Firebase config | FlutterFire `firebase_options`; project `ondemand-a16d1`; **no `android/app/google-services.json`**; **no `com.google.gms.google-services` plugin**; no secret print | PARTIAL |
| Signing | **no `android/key.properties`; no local keystore; no upload-key read; no key generated/replaced**; `build.gradle.kts` release `key.properties` + `release` + `keyAlias`,`keyPassword`,`storeFile`,`storePassword` + `keystoreProperties` optional `if exists`; release `signingConfig release`; CI-only `1.0.3+9`; checkpoint signer `CN=Sangaso Upload` + GitHub Actions run `47324424870` | BLOCKED local; existing CI artifact verified; **must reuse existing upload identity** |
| R8/ProGuard | Flutter release uses framework build; source has `proguard-rules.pro`? NO; Gradle source doesn't explicitly set `isMinifyEnabled`/`shrinkResources`; no app rules; actual release shrinking NOT verified | NOT TESTED |
| App icons + assets | launcher icons; `flutter_launcher_icons`; Flutter assets; adaptive icons | PASS inspection; on-device NOT TESTED |
| Crash/error handling | Sangaso error handling + admin audit + backend logs; `stderr.log`; no Crashlytics added | PARTIAL |
| Required Play artifact | **Android App Bundle `.aab`, not debug APK**; existing `app-release-1.0.3+9.aab` verified; any Open Testing upload must reuse exact verified signed artifact + version checks | PASS artifact; upload NOT performed |
| Firebase Android config + Play app signing fingerprints + production API + real push | can't verify without Play/Firebase + real device + owner; no fabrication | BLOCKED / NOT TESTED |

## Phase 8 Google Play Open Testing
**Not inspectable; no Play Console access.** Can't verify app/package `com.sangaso.app`, Open Testing vs `Production:0`, `Closed testing - Alpha`, version `1.0.3+9`, signing match, upload key, app signing key, `google-services` SHA, declarations, store listing, content rating, data safety, target audience, ads, permissions, countries, testers, tester links, release notes, privacy policy `https://sangaso.com/privacy.php`, terms, delete account `https://www.sangaso.com/?page=delete-account`, contact. **Release notes + tester instructions can be drafted but not claimed required;** sample notes "Initial Open Testing for Sangaso seeker/provider booking, messaging, reviews and notifications. Please report issues." 
**No publish, no rollout, no tester exposure; explicit owner approval required.** 

## Phase 6 Edge restoration
**Recheck BLOCKED.** `edge-owner-session` absent; `9333` down; no `DevToolsActivePort`. No restart; no kill; no profile; no other browser; no `tools.browser`. Owner `edge://inspect/#remote-debugging` + enable + approve + reload only `edge-owner-session`. Then inspect only Sangaso/cPanel + Play + Firebase + Google Cloud targets. 

## Defects
| ID | Sev | Defect | Evidence | Fix / test | Status |
|---|---|---|---|---|---|
| D1 | P1 | `createBooking` read-check-`.set`, no transaction | source `bookings.ts` | atomic `create`/transaction + tests | FAIL risk |
| D2 | P1 | Flutter `createBooking` not authoritative `POST /v1/bookings` + direct `.set` + `notify-created` | source | Option A + remove duplicate + test | PARTIAL |
| D3 | P1 | Flutter `updateBookingStatus` direct Firestore, no trusted `/status`, server transitions + event notifications not used by mobile | source | migrate + test | NOT STARTED |
| D4 | P1 | `cancelBooking` broader than `evaluateBookingTransition`; provider cancellation mismatch | source | explicit product + backend decision; tests | BLOCKED |
| D5 | P1 | Notification worker production env + QA + cron unverified | local only | Edge + QA + verify | BLOCKED |
| D6 | P1 | Release signing + `key.properties` + keystore unavailable; Play release checks | inspection | owner existing upload key; verify `aab` signing + Play + version | BLOCKED |
| D7 | P1 | `edge-owner-session` blocked | diagnostics | owner remote debugging + reload | BLOCKED |
| D8 | P2 | Full profile `/v1/profile/sync` app coverage not verified | source | verify signup + profile + consent + provider updates | PARTIAL |
| D9 | P2 | Real FCM + on-device seeker/provider + review QA | no QA device | QA test device + token + QA Firebase | NOT TESTED |
| D10 | P3 | `flutter analyze` 235 findings no errors; deprecation/const/lint | output | separate hygiene task; don't conflate release correctness | OPEN non-release |

## Regression tests accepted
- `flutter test` **122/122 PASS**. 
- backend **102/102 PASS** + `npm run build`. 
- outbox **14/14 PASS**. 
- Firestore rules deployed + allow/deny + backend-only; admin mutation QA; no QA prod customer. 
- `flutter analyze` no `error`, **235 lint/info**. 
- `flutter pub get`. **Debug APK PASS.** 
- `flutter build apk --debug` **not repeated this run.** 
- Existing **AAB verified** (no rebuild). 
- Website read-only pages + `/admin`. Backend health earlier. 

## Owner actions
1. Edge remote debugging + `edge-owner-session`. 
2. Isolated QA Firebase project + QA outbox + QA recipient + QA service account stored outside web root; QA device token; **no production customer**. 
3. Verify cPanel runtime/env + `SANGASO_FB_SA_PATH`, project, permissions + cron + wrapper; only if separately authorized. 
4. Decide provider cancellation + optional admin transitions + full Option A. 
5. Recover **existing** upload keystore + `key.properties` reference (not secrets in chat/Git/logs); verify Play app signing + matching version; owner review. 
6. Review/approve **Open Testing** tester list + release + declarations + rollout; explicit publish permission. 

## Recommended next engineering task
**Restore Edge → inspect QA/production runtime → land atomic `createBooking` + trusted Flutter Option A + cancellation reconciliation + test QA notification worker + regression → Play Open Testing review (no publish).**

---

## 2026-12-07 (run 2) — Booking integrity repair + Option A + isolated worker QA

**No deploy, no publish, no production cron, no production notifications, no signing change, no Edge restart. No secrets printed or written. No user files reset/overwritten.**

### 1. Booking creation is now transactional (backend)
- `backend-api/src/domain/bookings.ts` `createBooking` now runs the whole decision in one `runTransaction`: chain walk (fingerprint id → deterministic replacement chain), active-booking short-circuit, terminal successor, participant conflict check, booking write, and notification enqueue.
- `backend-api/src/domain/outbox.ts` gained `buildNotificationDocuments()` + `enqueueNotificationInTransaction()`; `enqueueNotification()` was refactored onto the same builder so inline and transactional paths produce identical documents.
- Booking write + `notifications` doc + `notificationOutbox` doc are therefore **atomic**; a crash can no longer persist a booking without its notification, or a notification without its booking.
- Concurrent identical requests serialise on the same deterministic document id inside the transaction, so exactly one booking and one `booking:{id}:created` event survive.
- Re-booking after a terminal status no longer uses a clock suffix. It uses `uuidV5(fingerprint|previousBookingId)` (`nextBookingIdForTerminal`), so concurrent retries contend for the **same** replacement document. `MAX_REBOOKING_CHAIN = 64` bounds the walk.
- Unknown/missing status, or a document at the fingerprint id belonging to different participants, now **fails closed** with `conflict`; it is never overwritten.
- `backend-api/src/routes/bookings.ts` create route now calls `processOutboxItemNow` best-effort after the transaction instead of re-enqueueing, so the inline fast path cannot duplicate the committed event.

### 2. Concurrency evidence (not sequential-only)
`backend-api/test/support/fakeFirestore.js` now implements buffered, Firestore-faithful transactions: read-version tracking, staged writes, conflict detection with automatic retry, and `armReadBarrier()` for deterministic interleaving. Tests assert real contention, e.g. `transactionRetries >= 1`, not just "ran twice in a row".

`backend-api/test/booking-integrity.test.js` (10 tests, all PASS):
1. concurrent identical requests create one booking and one event
2. concurrent retries after a terminal booking create exactly one replacement
3. an existing active booking short-circuits without a new event
4. a terminal booking allows a new deterministic booking and is preserved
5. an identifier held by different participants is never overwritten
6. `Idempotency-Key` replay returns the stored response and does not duplicate work
7. reusing an `Idempotency-Key` for a different payload is rejected
8. `notify-created` after a transactional create cannot duplicate the event
9. the outbox entry is durable even when inline delivery fails
10. lifecycle transitions match the actor contract (21-case matrix below)

### 3. Actor lifecycle (confirmed, unchanged semantics)
| Actor | Allowed transitions |
|---|---|
| Seeker | `requested → cancelled` |
| Provider | `requested → accepted`, `requested → declined`, `accepted → inProgress`, `inProgress → completed` |
| Admin | override transitions + separate `/v1/admin/bookings/:id/cancel` (`requested/accepted/inProgress`, `cancelledBy`, `reason`, `booking:{id}:admin-cancelled`) |

Provider self-cancel is **still not supported** (no transition, no UI). This remains a product decision, not a silent change. The full 21-case matrix is asserted by test 10.

### 4. Flutter moved to Option A (trusted API)
`app/lib/src/services/booking_service.dart`:
- `createBooking` → `POST /v1/bookings` with Bearer ID token, deterministic `Idempotency-Key` `booking-create-<uuidV5(fingerprint)>`, server-derived participant names/validation; no direct Firestore write, no `notify-created` duplication.
- `updateBookingStatus` (and `startJob`/`completeJob`/`cancelBooking`) → `POST /v1/bookings/:id/status`, key `booking-status-<id>-<status>`; server re-reads, authorises the participant and applies the transition table.
- Firestore is used **only** for realtime reads (`getBookingsForUser`).
- Injectable `tokenProvider` keeps tests offline; typed error surfacing for 4xx/5xx; 25 s timeout.

`app/test/services/booking_service_test.dart` (10 tests, all PASS) covers payload shape, deterministic retry key, slot variation, server-error surfacing, unauthenticated refusal, status transition + invalid-transition error, legacy booking reads, seeker ordering and provider scoping.

### 5. Isolated notification-worker QA — **PASS 9/9**
`backend-api/scripts/qa-outbox-worker-emulator.cjs` runs the real `dist/domain/outbox.js` against a loopback Firestore emulator (`demo-sangaso-local`), with **no credentials at all** and a scripted FCM transport double.
Safety rails: refuses non-loopback `FIRESTORE_EMULATOR_HOST`, refuses any other project id, clears only the emulator database, contacts no production endpoint.

| Case | Result | Evidence |
|---|---|---|
| successful delivery | PASS | attempts 1, sent, notification doc stored |
| duplicate event does not duplicate work | PASS | replay skipped, 1 send |
| concurrent workers deliver once | PASS | one worker sent, other skipped, 1 send |
| expired lease is reclaimed | PASS | attempts 2, sent |
| transient failure retries then succeeds | PASS | first failed, retried 1, attempts 2 |
| permanent invalid-token failure is terminal | PASS | token removed, done |
| retry exhaustion fails closed | PASS | attempts 8, failed |
| invalid token pruned without failing send | PASS | 1 pruned, 1 kept, sent |
| sender idempotency prevents a second push | PASS | duplicate flagged, 1 send |

**Real FCM device receipt is NOT TESTED** (no device/QA token). Production worker env, cPanel cron and service-account path remain **BLOCKED** (no Edge session).

### 6. Test + build evidence (this run)
- Backend `npm run build` → clean.
- Backend `npm test` → **112/112 PASS** (was 102; +10 integrity tests).
- `flutter test` → **122/122 PASS**.
- `flutter analyze` → **239 issues, 0 errors** (same pre-existing `depend_on_referenced_packages` class).
- Worker emulator QA → **9/9 PASS**, emulator stopped afterwards (port 8080 closed).
- Live read-only website + `https://api.sangaso.com/health` → earlier PASS, not repeated.

### 7. Defect status update
| ID | Sev | Before | Now | Note |
|---|---|---|---|---|
| D1 | P1 | `createBooking` read-check-`.set`, no transaction | **FIXED (local)** | transactional create + 10 integrity tests; **not deployed** |
| D2 | P1 | Flutter create not authoritative | **FIXED (local)** | `POST /v1/bookings`; needs live API QA |
| D3 | P1 | Flutter status direct Firestore | **FIXED (local)** | `POST /v1/bookings/:id/status`; needs live API QA |
| D4 | P1 | seeker/provider cancellation mismatch | **RESOLVED for seeker; provider self-cancel still unsupported** | actor matrix asserted; provider decision left to owner |
| D5 | P1 | worker prod env + QA unverified | **PARTIAL** | isolated worker QA 9/9 PASS; production runtime still BLOCKED |
| D6 | P1 | signing/keystore + Play checks | **BLOCKED** | unchanged |
| D7 | P1 | `edge-owner-session` blocked | **BLOCKED** | unchanged |
| D9 | P2 | real FCM + on-device journeys | **NOT TESTED** | unchanged |
| D10 | P3 | analyzer lint noise | **OPEN** | 239 non-error findings |

### 8. Android artifact staleness (important)
The existing `app/artifacts/app-release-1.0.3+9.aab` (47,040,971 bytes, SHA-256 `CFF2EB7D97181B668337CE10F9B096798CB22757F029D761E57D2E1BD91D776F`, `com.sangaso.app`, versionCode 9, versionName 1.0.3) now **predates this run’s source changes**. It must **not** be uploaded as proof of the repaired app. A rebuilt, correctly signed AAB (using the existing upload identity) is required before Open Testing; signing remains BLOCKED locally.

### 9. Honest limits
- The Firestore fake is faithful for conflict/retry semantics but is not the real database; the real-database proof still needs a live/staging run.
- Legacy bookings created by the previously deployed timestamp-suffix scheme are ignored by the new chain (narrow P3 caveat).
- No website authenticated seeker/provider/admin journey was executed; no Play Console inspection; no production deploy.

### 10. Owner decisions still open
1. Provider self-cancellation: keep unsupported, or authorise a backend transition + notification + tests.
2. Approve deployment of the transactional backend (currently **not** on production).
3. Existing upload keystore recovery + Play app-signing verification; rebuild AAB from current source.
4. Edge remote debugging so production/worker/cPanel/Play checks can run.

## 2026-12-08 (run 3) - Real Firestore emulator proof, rebooking boundary, cancellation audit, live-site QA

No deploy, no publish, no cron, no production writes, no signing changes, no secret output. Every write below was against the loopback emulator pinned to project `demo-sangaso-local`.

### 1. Booking create + notification + outbox on the real Firestore emulator - **PASS 9/9**

Harness: `backend-api/scripts/qa-booking-emulator.cjs`. It loads the compiled `dist/app.js` and `dist/domain/bookings.js` (the same code intended for cPanel), injects fake Auth/Messaging doubles, uses the Admin SDK against the Firestore emulator v1.22.0 on `127.0.0.1:8080`, and refuses any non-loopback host or non-`demo-sangaso-local` project.

| Case | Result | What it proves |
|---|---|---|
| deterministic UUIDv5 id + server-authoritative fields | PASS | spoofed seeker/provider names are ignored; server Timestamps; notification + outbox written in the same transaction |
| 8 simultaneous identical creates | PASS | 7x200 + 1x201; exactly 1 booking, 1 notification, 1 outbox item |
| existing active booking short-circuits | PASS | no second event or notification for the same slot |
| 6 concurrent creates after a terminal booking | PASS | exactly 1 replacement at the deterministic chain id; terminal booking preserved; +1 notification, +1 outbox |
| cross-participant collision | PASS | 409 `conflict`; existing document preserved; no notification |
| Idempotency-Key replay + payload mismatch | PASS | replay marked `Idempotency-Replayed: true`; changed payload yields 409 `idempotency_conflict`; no extra booking |
| duplicate event prevention via `notify-created` | PASS | `duplicate: true`; no additional notification |
| rebooking chain boundary | PASS | 63 terminal bookings -> 64th allowed; 64 terminal -> 3 concurrent requests all 409 with zero writes; repeated request at the limit returns 200 `created:false` |
| rejection leaves no partial writes | PASS | before/after identical: 198 bookings, 9 notifications, 9 outbox items |

The emulator was stopped after the run and port 8080 was confirmed closed.

### 2. Backend regression suite - **PASS 116/116**

- `npm run build` clean; `npm test` -> **116/116 PASS**.
- `test/booking-integrity.test.js` -> **14/14 PASS** after adding four chain-boundary cases: below limit, exactly at limit, beyond limit, and a conflicting document inside the chain.

### 3. Cancellation / lifecycle consistency - **PASS on inspection; live-user runtime BLOCKED**

| Action | Website SPA | Flutter | Backend domain | Firestore rules | Verdict |
|---|---|---|---|---|---|
| Seeker cancels `requested` -> `cancelled` | button only on `requested`; re-reads `seekerId` and status; calls API | button only on `requested`; API | seeker + `requested` only | seeker + `requested` only | consistent |
| Provider accepts/declines `requested` | modal offers `accepted`/`declined` only | Accept / Decline | yes | yes | consistent |
| Provider starts `accepted` -> `inProgress` | modal offers `inProgress` only | Start Job | yes | yes | consistent |
| Provider completes `inProgress` -> `completed` | modal offers `completed` only | Complete Job | yes | yes | consistent |
| Provider self-cancel | absent | absent | rejected | rejected | intentionally unsupported |
| Admin cancel/override | **no UI** | **no UI** | `POST /v1/admin/bookings/:id/cancel` (staff `bookings.resolve`, reason, audit, both parties notified) | `canResolveBookings()` | API-only gap |

Local-only website repairs (not deployed; live site still runs the old file):
1. Provider **Update Status** is now rendered only when `BK_NEXT[status]` has a transition. Previously it appeared on `completed`/`declined`/`cancelled` cards and failed only after the click.
2. `BK_NEXT` is declared before the first provider render, removing a temporal-dead-zone risk.
3. The status modal already filtered its options through `BK_NEXT`; no change was needed there.
4. The service name passed into the provider button's inline handler is now JSON+HTML encoded. Names containing `'`, `"`, `</script>`, newlines, backslashes and `&` were exercised: 6/6 parse and deliver the exact name.
5. `fmtD`/`fmtDT` now accept Firestore `Timestamp`, API `{_seconds,_nanoseconds}` / `{seconds,nanoseconds}`, ISO strings and `Date`. Fixture check 7/7 correct, invalid input falls back to the existing em dash placeholder.

Matrix harness: 12/12 role x status expectations (seeker cancel only on `requested`; provider update only on active statuses; review only on `completed`; chat hidden on terminal states). Inline-script syntax check parsed all six inline blocks; the only failure is the expected PHP-placeholder block (`let AUTH_MAIL_CUSTOM = <?= ... ?>;`).

### 4. Live public website QA (production, read-only) - **PARTIAL PASS**

- `/`, `/services.php`, `/contact.php`, `/privacy.php`, `/terms.php`, `/delete-account.php`, `/auth-action.php` -> HTTP 200, correct titles, no PHP fatal/warning markers.
- `https://api.sangaso.com/health` -> 200 `{"status":"ok","service":"sangaso-api"}`. This proves the service is up, not that the repaired build is deployed.
- Services grid: 10 active services; search `clean` -> 2 results; category `Plumbing` -> 2; **Load More** 8 -> 10 then "All 10 services shown"; 0 console errors; 60 requests on the root page, none >= 400.
- Contact form: HTML5 required validation blocks an empty submit. Login modal opens/closes; signup exposes role/category and TOS/privacy checkboxes.
- Admin console (existing signed-in admin session, read-only): 11 panes loaded; 69 accounts (26 providers, 41 seekers, remainder admins/staff), 10 active services of 14, 26 pending KYC, 47 bookings (20 requested / 8 completed / 1 declined / 18 cancelled), 3 reviews at 4.3 avg, 0 open reports; booking status filter 47 -> 8 completed -> 47; no console errors.
- Defects found live:
  - Notifications pane rendered **50x "Invalid Date"** because API timestamps arrive as `{_seconds,_nanoseconds}`. Fixed in local source (item 5 above); **not deployed**.
  - Team pane shows "No staff accounts" while `/v1/admin/admins` returns `{admins:[]}` even for the signed-in owner. The endpoint lists only users carrying a `staffRole` field; the owner identity is claims-based. Display gap, not a permission bypass.
  - Admin cancel exists only as an API; neither console exposes it.
- **BLOCKED:** authenticated seeker/provider journeys (no test accounts/credentials provided); admin write actions (KYC approve/reject, notification send, role/bans, cancel) were deliberately not executed - no authorization to mutate production.
- Host note: sessions are origin-scoped, so `sangaso.com` was signed in while `www.sangaso.com` was signed out. A canonical-host redirect should be decided before launch.

### 5. Flutter QA - **PASS**

- `flutter analyze` -> **239 issues, 0 errors** (same pre-existing `depend_on_referenced_packages` / lint-noise class as run 2).
- `flutter test` -> **122/122 PASS** (01:14).
- The booking action bar matches the backend/rules matrix above; status writes go through `POST /v1/bookings/:id/status` with simple-auth bearer token and deterministic `Idempotency-Key`; failures surface the server message in a SnackBar; the details page is not popped by the confirmation dialog.
- **NOT TESTED:** live mobile booking/status against `https://api.sangaso.com` (backend fix undeployed); real FCM receipt on a device.

### 6. Deployment checklist (NOT EXECUTED; owner + environment still BLOCKED)

1. Rotate/revoke the Phase 8 OpenRouter key and confirm no secret backup remains under any web root.
2. Create the Firebase service account for `ondemand-a16d1`; store at `/home/chriss/etc/sangaso/firebase-service-account.json`, mode `0600`, outside `public_html`.
3. Set cPanel Node.js App (Node 22.x, startup `app.js`, app root `/home/chriss/sangaso-api`): `NODE_ENV=production`, `SANGASO_FIREBASE_PROJECT_ID`, `SANGASO_FB_SA_PATH`, a new `SANGASO_WORKER_SECRET` (>=32 chars), `SANGASO_API_ALLOWED_ORIGINS=https://sangaso.com,https://www.sangaso.com`, `SANGASO_TRUST_PROXY=1`, `SANGASO_API_MAX_BODY_BYTES=65536`, `LOG_LEVEL=info`.
4. Deploy only `app.js`, `package.json`, `package-lock.json`, `dist/**`; run `npm ci --omit=dev` on the server. Never deploy `src/`, `test/`, service-account JSON, or a real `.env`.
5. Restart the app; confirm startup log `sangaso_api_started` contains no sensitive fields.
6. Smoke: `/health` 200; `POST /v1/bookings` without token 401; `POST /internal/worker/process-outbox` without secret 401; CORS allowed origin passes, disallowed origin rejected.
7. Cron every minute through a `0700` wrapper that sources the secret from a file outside the web root (or `node dist/worker-cli.js`). Do not embed the raw secret in crontab.
8. Watch `notificationOutbox` drain, `outbox_delivery_failed`, 401/403/409 rates and the Passenger/cron logs. Rollback = restore the previous app version, keep Firestore data, rotate the worker secret if compromise is suspected.
9. Only after a confidence window, run real-device E2E with test accounts and consider tightening client-write rules.

The backend is not a Git repository, so this checklist assumes a file-level deployment of the tested `dist/`.

### 7. Android / Play Open Testing checklist (BLOCKED)

Current state: `version: 1.0.3+9`, `applicationId com.sangaso.app`; `android/key.properties` is **absent**; `build.gradle.kts` points release signing at that file, so a release build cannot be signed; no `.jks`/`.keystore` was found. `google-services.json` is absent, but `lib/firebase_options.dart` exists and is the FlutterFire path (acceptable). The existing `artifacts/app-release-1.0.3+9.aab` (47,040,971 bytes, SHA-256 `CFF2EB7D97181B668337CE10F9B096798CB22757F029D761E57D2E1BD91D776F`) predates these repairs and must not be uploaded as proof.

1. Recover the upload keystore or confirm Play App Signing custody; restore `key.properties` outside version control (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`).
2. Build from the repaired commit: `flutter build appbundle --release`; verify with `jarsigner -verify` and `bundletool` that the AAB is signed, `com.sangaso.app`, and versionCode is unused (9 was reported free on 2026-12-04; bump to 10 if that has changed).
3. Install the same build on a physical API 35+ device and execute seeker and provider journeys, including booking create, accept, start, complete, cancel and notification receipt.
4. Complete Play declarations: Data safety, content rating, privacy policy (`https://sangaso.com/privacy.php`), account deletion (`https://sangaso.com/delete-account.php`), ads/no-ads, target audience.
5. Prepare store listing (icon, feature graphic, screenshots, short/full description) and tester list; move internal -> closed -> open testing.
6. Keep signing material and worker secrets out of Git, logs and screenshots; never rotate the upload key after the first production upload without Play support.

Play Console inspection remains **BLOCKED** (no authorized access this run).

### 8. Defect register update

| ID | Sev | Status now | Note |
|---|---|---|---|
| D1 | P1 | FIXED (local) | transactional create proven on the real emulator; **not deployed** |
| D2 | P1 | FIXED (local) | Flutter creates via API; live API run NOT TESTED |
| D3 | P1 | FIXED (local) | Flutter status via API; live API run NOT TESTED |
| D4 | P1 | RESOLVED for seeker; provider self-cancel unsupported by design | all four layers agree |
| D5 | P1 | PARTIAL | worker 9/9 on emulator; production runtime/cron BLOCKED |
| D6 | P1 | BLOCKED | no keystore/key.properties; stale AAB |
| D7 | P1 | BLOCKED | no owner browser session for production checks |
| D9 | P2 | NOT TESTED | real FCM/device journeys |
| D10 | P3 | OPEN | 239 analyzer infos/warnings, 0 errors |
| D11 | P2 | FIXED (local) | admin notifications rendered "Invalid Date" x50 |
| D12 | P3 | FIXED (local) | provider Update Status advertised on terminal bookings |
| D13 | P3 | OPEN | admin cancel API exists but no console UI |
| D14 | P3 | OPEN | owner not listed in Team pane despite admin session |

### 9. Honest limits

- The emulator is not production: deployed rules/index configuration, credentials and network behaviour still differ. Concurrency is proven against the emulator, not production.
- `createBooking` reads users/services outside the transaction. The booking + notification + outbox writes are atomic, but a provider role/service change racing the create is not revalidated inside the transaction (narrow P3 residual).
- The local website repairs are unverified in a browser; the deployed site still shows the old behaviour.
- No authenticated seeker/provider journey, no Play Console inspection, no real FCM receipt, no production deploy.
