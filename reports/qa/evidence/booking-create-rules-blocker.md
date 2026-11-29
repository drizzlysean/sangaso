# Booking creation blocker on authoritative rules

## Observed on physical device

- Device: Google Pixel 7a (`192.168.1.33:42093`), app `com.sangaso.app` build `D18AE4E94B3C57AA4D26CE5993E2E0045D530FE7839EE8`.
- Local project: `demo-sangaso-local`; emulators loaded `app/firebase-rules.local.json`, which points to the authoritative `app/firestore.rules`.
- Auth state: signed in as the seeded demo seeker UID `EnezUNmt7tBQ7hVb4HXDM5cxbvKW` (authenticated, non-admin).
- Operation: normal app booking submit from Search -> service -> Book Now -> Confirm Booking.
- UI result: `We couldn't submit your booking. Please check your connection and try again.`
- Firestore result before and after: 4 related booking documents; no new app booking was created.

## Exact client operation and authorization failure

`lib/src/services/booking_service.dart:74` performed a single-document existence read before writing:

```dart
final existing = await _firestore.collection('bookings').doc(id).get();
```

The generated id was `8704b6cb-037c-527f-9763-cdde501bc2e6`, which did not exist yet.

Logcat:

```text
W Firestore: Listen for Query(target=Query(bookings/8704b6cb-037c-527f-9763-cdde501bc2e6 order by __name__);limitType=LIMIT_TO_FIRST) failed: Status{code=PERMISSION_DENIED, description=
W Firestore: evaluation error at L356:22 for 'get' @ L356, Null value error. for 'get' @ L356, cause=null}
```

## Exact authoritative rule

`firestore.rules:355-358`:

```text
match /bookings/{bookingId} {
  allow read: if isAdmin()
    || (isAuthenticated()
      && request.auth.uid in [resource.data.seekerId, resource.data.providerId]);
```

For a document that does not exist, `resource.data` is null, so the participant comparison cannot be evaluated. This is an authoritative rules outcome, not a prior allow-all emulator result. No rule was weakened or changed.

## Resolution direction

Keep `firestore.rules` unchanged. Change the client to look up the idempotency key with a document-id **query** (`where(FieldPath.documentId, isEqualTo: id).limit(1)`), which evaluates rules only against documents that actually exist. The eventual `set()` remains governed by the authoritative create rule at `firestore.rules:360-375`.
