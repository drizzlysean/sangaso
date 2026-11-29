# Booking list blocker on authoritative rules

> **Status: resolved and verified.** Owner approved the equivalent null-safe participant read below.
> It was applied to `firestore.rules` and verified by `local-test/rules-auth-test.js` (20/20 PASS).
> See `booking-lookup-rules-resolution.md` for both rules findings and the client-side fallback.

## Observed on physical device

- Device: Google Pixel 7a (`192.168.1.33:42093`), final QA APK SHA-256 `E9F85FD268427EBB456630ECB8209532C2067A174468B6DF674568AA8D6B4E7A`.
- Local project: `demo-sangaso-local`; emulators loaded the authoritative `app/firestore.rules` via `app/firebase-rules.local.json`.
- Auth state: signed in as the seeded demo seeker UID `EnezUNmt7tBQ7hVb4HXDM5cxbvKW` (authenticated, non-admin).
- UI result: Bookings tab shows `No active bookings`; Home shows `No bookings yet`, even though 4 related booking documents exist in Firestore.

## Exact client operation and authorization failure

`lib/src/services/booking_service.dart:115-119` lists bookings with:

```dart
_firestore
    .collection('bookings')
    .where(field, isEqualTo: userId)
    .snapshots()
```

where `field` is `seekerId` for seekers and `providerId` for providers.

Logcat:

```text
W Firestore: Listen for Query(target=Query(bookings where seekerId==EnezUNmt7tBQ7hVb4HXDM5cxbvKW order by __name__);limitType=LIMIT_TO_FIRST) failed: Status{code=PERMISSION_DENIED, description=
W Firestore: Property providerId is undefined on object. for 'list' @ L356, cause=null}
```

Confirmed independently with a rules-enabled REST `runQuery` as the same authenticated seeker:

```text
seekerId query STATUS=403
{"error":{"code":403,"message":"\nProperty providerId is undefined on object. for 'list' @ L356","status":"PERMISSION_DENIED"}}

providerId query STATUS=403
{"error":{"code":403,"message":"\nProperty seekerId is undefined on object. for 'list' @ L356","status":"PERMISSION_DENIED"}}
```

## Exact authoritative rule

`firestore.rules:355-358`:

```text
match /bookings/{bookingId} {
  allow read: if isAdmin()
    || (isAuthenticated()
      && request.auth.uid in [resource.data.seekerId, resource.data.providerId]);
```

During a list query the emulator evaluates this rule against a partial query object; the field not used in the query filter is undefined, so the `in [...]` expression throws and Firestore returns `PERMISSION_DENIED`. Single-document gets pass (verified in `booking-rules-auth.json`), but list/getBookingsForUser cannot pass.

No rule was changed. This is not a result from the earlier allow-all emulator.

## Proposed change (requires owner approval)

Replace the array-membership expression with a null-safe equivalent that preserves participant-only access:

```text
allow read: if isAdmin()
  || (isAuthenticated()
    && (resource.data.get('seekerId', '') == request.auth.uid
      || resource.data.get('providerId', '') == request.auth.uid));
```

For complete booking documents this grants exactly the same users as the current rule. It only removes the runtime error for query candidates where the unfiltered field is absent. It does not grant admin, unrelated-user, or cross-user access.
