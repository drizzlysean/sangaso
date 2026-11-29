# FCM token registration and unread-notification index repair

## Scope and isolation

- Project used throughout: `demo-sangaso-local` only.
- Emulators started with `firebase emulators:start --project demo-sangaso-local --config firebase-functions.local.json --only auth,functions,firestore`.
- Authoritative `app/firestore.rules` was loaded by the Firestore emulator; no allow-all or substitute rules were used for verification.
- No production Firebase project, production write, real FCM token, real push, production admin claim, website change, Play upload, merge, push, or deploy was performed.
- All token values used by harnesses and the device build were synthetic strings.

## Old contract found before repair

Source: `reports/qa/evidence/fcm-pre-repair-inventory.md`.

- Device tokens were stored on the user document as a dynamic map:
  `users/{uid}.fcmTokens = { "<raw FCM token>": <serverTimestamp> }`.
- The only client writer was `lib/src/services/fcm_service.dart`.
- No Cloud Function, website backend consumer, or production sender used that map.
- Rules validated the map with `Map.values().all(...)`, which the authoritative local rules engine reported as an unknown function.
- Token refresh, logout, and account switching were unreliable because the client wrote a new map key without a validated document model.

## New architecture implemented

### Token documents

Tokens now live in an owner-scoped subcollection:

```text
users/{uid}/fcmTokens/{tokenId}
```

Document schema (exact fields only):

```json
{
  "token": "string, 1-512 characters",
  "platform": "android | ios | web",
  "createdAt": "timestamp",
  "updatedAt": "timestamp"
}
```

- `tokenId` is the deterministic SHA-256 hex of the token, generated in the client with `package:crypto`.
- Re-registering the same token updates one document instead of creating duplicates.
- Different installed app instances produce different documents, so multi-device registration survives refresh.
- On refresh for the same signed-in account, the old token document is deleted in the same batch as the new token write.
- Sign-out removes only the cached token for the account that registered it.
- Platform token deletion remains best-effort and never blocks sign-out.
- The legacy `users/{uid}.fcmTokens` map remains readable for existing documents but is no longer client-writable.

### Rules

`firestore.rules` now has:

- `isValidLegacyFcmTokens` for read-only compatibility with legacy user documents. This deliberately avoids the unsupported `Map.values().all(...)` call.
- `isValidFcmTokenData`: exact fields, string token 1-512 chars, allowed platform, timestamps, and `updatedAt >= createdAt`.
- `isValidFcmTokenUpdate`: full schema validity plus immutable `token`, `platform`, and `createdAt`; `updatedAt` may advance.
- Owner-only read/create/update/delete under `users/{userId}/fcmTokens/{tokenId}`.
- Legacy map field removed from the client-update allowlist and blocked on user creation.
- No admin bypass for ordinary users; admin-only paths elsewhere are unchanged.

### Client

`lib/src/services/fcm_service.dart` now:

- uses `users/{uid}/fcmTokens/{sha256(token)}`;
- validates token and platform before writing;
- uses server timestamps for `createdAt`/`updatedAt`;
- serializes token refresh writes;
- removes the superseded document for the same account;
- supports injectable token provider, refresh stream, and platform for tests;
- accepts a compile-time synthetic token override only for isolated QA builds:
  `SANGASO_FCM_SYNTHETIC_TOKEN`.

`pubspec.yaml` and `pubspec.lock` now declare `crypto: ^3.0.3` as a direct dependency.

## Unread-notification index

Added exactly one index to `firestore.indexes.json`:

```json
{
  "collectionGroup": "notifications",
  "queryScope": "COLLECTION",
  "fields": [
    { "fieldPath": "userId", "order": "ASCENDING" },
    { "fieldPath": "isRead", "order": "ASCENDING" }
  ]
}
```

This matches the real query in `lib/src/services/notification_service.dart` (`userId == currentUid`, `isRead == false`, with a `createdAt` sort applied client-side in the model stream). The documented Firestore index JSON format was checked against <https://firebase.google.com/docs/reference/firestore/indexes>. JSON validation reported `json_valid=true`, `index_count=9`, and the new field list exactly as above. The index was not deployed.

## Verification results

All commands ran against `demo-sangaso-local` with the authoritative rules.

| Check | Result |
| --- | ---: |
| `flutter pub get` | PASS |
| Targeted `flutter analyze` (FCM service + new unit test) | PASS, no issues |
| Targeted `flutter test test/services/fcm_service_test.dart` | PASS, 5/5 |
| Full `flutter test --no-pub` | PASS, 122/122 |
| `firestore.indexes.json` syntax and definition | PASS |
| `git diff --check` | PASS |
| Emulator startup with authoritative rules/functions | PASS, no rule compile errors |
| `local-test/fcm-token-test.js` | PASS, 25/25 |
| `local-test/functions-notifications-test.js` | PASS, 106/106 |
| `local-test/rules-auth-test.js` | PASS, 20/20 |
| `npm --prefix functions run build` | PASS |

Evidence files are under `reports/qa/evidence/`, including:

- `fcm-token-test.json` / `fcm-token-test.log`
- `functions-notifications-auth.json` / `functions-notifications-auth.log`
- `booking-rules-auth-with-functions.json` / `booking-rules-auth-with-functions.log`
- `fcm-repair-targeted-analyze.log`, `fcm-repair-targeted-tests.log`, `fcm-repair-full-tests.log`
- `fcm-repair-index-validation.log`, `fcm-repair-diff-check.log`, `functions-build-final.log`
- `fcm-repair-emulators.log`, `fcm-repair-seed.log`

### Token lifecycle and negative coverage (25/25)

Covered:

- initial registration;
- owner read-back;
- re-registration with no duplicate document;
- second device stored separately;
- refresh removes the superseded token and does not accumulate stale documents;
- removal/replacement and account switching;
- unauthenticated registration denied;
- cross-user register, read, and delete denied;
- non-string, empty, oversized, and unexpected-field writes denied;
- legacy map write denied;
- denied cross-account delete leaves the document intact.

All writes used synthetic token strings. No real token value was printed into evidence.

## Physical-device QA status

- A debug APK was built with `SANGASO_USE_EMULATORS=true`, `SANGASO_EMULATOR_HOST=127.0.0.1`, and the synthetic token `synthetic-device-pixel7a-20261129`.
- APK SHA-256: `FC4B88A0F9DFAEBCDC6B1B6F549C73730AFDA8E0D094B0486EA2820983F6F316`.
- The APK was installed with `adb install -r` and ADB reverse mappings were added for `9099`, `8080`, `5001`, and `9199`.
- The borrowed Pixel 7a disconnected during the attempted synthetic sign-in flow.
- The user explicitly asked to skip the physical-device retest and continue with the already-passing local backend verification.

Physical-device synthetic token registration is therefore **NOT VERIFIED** and is intentionally not a release gate for this local repair. The REST/rules-backed token harness verified the same schema and lifecycle directly against the authoritative emulator rules.

## FCM sending capability finding

No actual FCM sender exists in the current codebase:

- `functions/src/index.ts` creates notification documents, but does not call Firebase Admin Messaging.
- Compiled `functions/lib/index.js` has no send path.
- The website backend only carries `messagingSenderId` configuration and has no sender.

Therefore notification documents are produced, but no push message is delivered. This is a separate missing capability, not fixed by this token/index repair.

### Proposed trusted Admin SDK architecture (documented only, not implemented)

1. Keep all token writes client-side and owner-scoped as implemented here.
2. Add a Cloud Functions v2 Firestore trigger on `notifications/{notificationId}` create.
3. In the trusted function, resolve `userId`, read that user's `fcmTokens` subcollection, and send with Firebase Admin SDK `messaging.sendEach`/`send` using the service account available to Functions.
4. Send only non-sensitive `type`, `relatedId`, title, and body data; never include tokens or PII in the payload.
5. On `UnregisteredError` or invalid-argument responses, delete that owner's stale token document.
6. Use staged credentials/config and synthetic tokens in local/CI; never use production FCM credentials in local QA.
7. Add idempotency and structured logs without token values.

## Production verification status

| Item | Status |
| --- | --- |
| Token subcollection rules | LOCAL VERIFIED, NOT DEPLOYED |
| Token registration/refresh/removal client code | LOCAL VERIFIED |
| Unread-notification composite index | LOCAL DEFINED, NOT DEPLOYED |
| Production index existence | NOT VERIFIED |
| Production FCM delivery | NOT IMPLEMENTED / NOT VERIFIED |
| Release readiness | NO-GO until rules/index/Functions are deployed in a controlled step and the missing sender is implemented and verified |

## Remaining external steps

- Deploy `firestore.rules` and `firestore.indexes.json` to the intended non-production environment first, then production after approval.
- Implement and test the trusted Admin SDK sender described above.
- Optional: repeat the Pixel 7a synthetic-token registration flow with the device available and capture a token document read-back. This was skipped at the user's request because the device was borrowed.
- Re-run final release QA after those deployments; this local verification alone is not production proof.
