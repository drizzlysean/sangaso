# Booking lookup authorization resolution

## Two authoritative-rules failures found on the Pixel 7a

All emulator runs used `demo-sangaso-local` and `firebase-rules.local.json`, which loads the real
`app/firestore.rules`. No allow-all rule file was used for authorization results.

### 1. Booking list queries were denied

Client: `lib/src/services/booking_service.dart` `getBookingsForUser()`.

```dart
_firestore.collection('bookings').where(field, isEqualTo: userId).snapshots()
```

Original rule at `firestore.rules:355-358`:

```text
allow read: if isAdmin()
  || (isAuthenticated()
    && request.auth.uid in [resource.data.seekerId, resource.data.providerId]);
```

Firestore evaluated the rule against a partial query object. The field not used in the query filter
was undefined, so the `in [...]` expression threw:

```text
W Firestore: Listen for Query(target=Query(bookings where seekerId==...)) failed: PERMISSION_DENIED
W Firestore: Property providerId is undefined on object. for 'list' @ L356, cause=null
```

Owner approved an equivalent, non-widening fix:

```text
allow read: if isAdmin()
  || (isAuthenticated()
    && (resource.data.get('seekerId', '') == request.auth.uid
      || resource.data.get('providerId', '') == request.auth.uid));
```

Verification: `local-test/rules-auth-test.js` now includes seeker/provider list success and
unrelated-account list denial. See `booking-rules-auth.json` (20/20 PASS).

### 2. Missing-document idempotency lookup was denied

Client: `createBooking()` deterministic idempotency lookup.

```dart
_firestore.collection('bookings').where(FieldPath.documentId, isEqualTo: id).limit(1).get()
```

The authoritative rule denies a query whose candidate has no participant fields:

```text
__name__ STATUS=403
{"error":{"code":403,"message":"\nfalse for 'list' @ L356","status":"PERMISSION_DENIED"}}
```

The rules harness records this explicitly as `missing booking id query is denied by rules`.
The client now catches only `FirebaseException` with code `permission-denied` for this lookup and
treats it as no visible idempotency record. It does not bypass creation authorization: the create
rule still requires `request.resource.data.seekerId == request.auth.uid`.

No production rules were deployed. These results are from the local emulator only.
