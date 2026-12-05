import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../models/booking_model.dart';
import '../models/public_profile_model.dart';

abstract class BookingService {
  Future<String> createBooking({
    required String seekerId,
    required String providerId,
    required String serviceType,
    required DateTime scheduledTime,
    required String address,
    required double price,
    String? specialInstructions,
    String? serviceId,
    String? serviceName,
  });

  Stream<List<BookingModel>> getBookingsForUser(String userId, bool isProvider);
  Future<void> updateBookingStatus(String bookingId, BookingStatus status);
}

class FirebaseBookingService implements BookingService {
  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;
  final http.Client? _httpClient;
  final String _apiBase;

  FirebaseBookingService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    http.Client? httpClient,
    String apiBase = 'https://api.sangaso.com',
  })  : _firestoreOverride = firestore,
        _authOverride = auth,
        _httpClient = httpClient,
        _apiBase = apiBase;

  FirebaseFirestore get _firestore =>
      _firestoreOverride ?? FirebaseFirestore.instance;

  @override
  Future<String> createBooking({
    required String seekerId,
    required String providerId,
    required String serviceType,
    required DateTime scheduledTime,
    required String address,
    required double price,
    String? specialInstructions,
    String? serviceId,
    String? serviceName,
  }) async {
    // The seeker reads only their own document; the provider is read from the
    // non-PII public projection because users/{uid} is self/admin-only.
    final seekerDoc = await _firestore.collection('users').doc(seekerId).get();
    final providerDoc = await _firestore
        .collection('publicProfiles')
        .doc(providerId)
        .get();

    if (!seekerDoc.exists || !providerDoc.exists) {
      throw StateError('Booking participant is not available.');
    }

    final seekerData = seekerDoc.data()!;
    if (seekerData['isBanned'] == true || seekerData['isSuspended'] == true) {
      throw StateError('This account cannot create bookings.');
    }

    final provider = PublicProfileModel.fromDoc(providerDoc);
    if (!provider.isDiscoverable) {
      throw StateError('This provider is not available for bookings.');
    }

    // Stable idempotency key: a client retrying an identical request
    // (same seeker, provider, slot and address) maps onto one booking.
    final fingerprint =
        '$seekerId|$providerId|${scheduledTime.toUtc().millisecondsSinceEpoch}|${address.trim().toLowerCase()}';
    var id = const Uuid().v5(
        '6ba7b811-9dad-11d1-80b4-00c04fd430c8', fingerprint);

    // Query by document id instead of reading the document directly. A direct
    // get() on a not-yet-created booking is denied by firestore.rules because
    // resource.data is null. Authoritative rules also deny a missing-document
    // query, so a permission-denied lookup is treated as "no visible record";
    // the create rule still binds the booking to the authenticated seeker.
    QuerySnapshot<Map<String, dynamic>>? existingQuery;
    try {
      existingQuery = await _firestore
          .collection('bookings')
          .where(FieldPath.documentId, isEqualTo: id)
          .limit(1)
          .get();
    } on FirebaseException catch (error) {
      if (error.code != 'permission-denied') rethrow;
    }
    final existingDocs =
        existingQuery?.docs ?? <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    final existingData =
        existingDocs.isEmpty ? null : existingDocs.first.data();
    if (existingData != null && existingData.containsKey('status')) {
      final status = existingData['status'];
      final activeStatuses = {'requested', 'accepted', 'inProgress'};
      if (activeStatuses.contains(status)) {
        return id;
      }
      // Previous identical request reached a terminal state - new booking.
      id = const Uuid().v5(
          '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
          '$fingerprint|${DateTime.now().toIso8601String()}');
    }

    final booking = BookingModel(
      id: id,
      seekerId: seekerId,
      providerId: providerId,
      serviceType: serviceType,
      scheduledTime: scheduledTime,
      address: address,
      price: price,
      status: BookingStatus.requested,
      createdAt: DateTime.now(),
      // Non-PII display names only. Contacts and emails are not copied from
      // users/{uid}; backend triggers own notification creation.
      seekerName: seekerData['displayName'] as String?,
      providerName: provider.tradingName ?? provider.displayName ?? 'Provider',
      specialInstructions: specialInstructions,
      serviceId: serviceId,
      serviceName: serviceName,
    );

    await _firestore.collection('bookings').doc(id).set(booking.toMap());
    // Notify the trusted backend for idempotent event processing. No second
    // notification engine; deterministic event id booking:{id}:created.
    await _notifyCreated(id);
    return id;
  }

  Future<void> _notifyCreated(String bookingId) async {
    // Already-created booking forwarded to the trusted endpoint. Never creates
    // a recipient client-side; never throws; no duplicate notification.
    try {
      final token = await _idToken();
      if (token == null) return;
      final client = _httpClient ?? http.Client();
      try {
        await client.post(
          Uri.parse('$_apiBase/v1/bookings/${Uri.encodeComponent(bookingId)}/notify-created'),
          headers: {
            'Authorization': 'Bearer $token',
            'content-type': 'application/json',
            'Idempotency-Key': 'booking-created-$bookingId',
          },
          body: jsonEncode(<String, dynamic>{}),
        );
      } finally {
        if (_httpClient == null) client.close();
      }
    } catch (_) {
      // Booking is already persisted; notification forwarding is best-effort.
    }
  }

  Future<String?> _idToken() async {
    try {
      final auth = _authOverride ?? FirebaseAuth.instance;
      return await auth.currentUser?.getIdToken();
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<List<BookingModel>> getBookingsForUser(
    String userId,
    bool isProvider,
  ) {
    final field = isProvider ? 'providerId' : 'seekerId';
    return _firestore
        .collection('bookings')
        .where(field, isEqualTo: userId)
        .snapshots()
        .map((snapshot) {
      final bookings = snapshot.docs
          .map((doc) => BookingModel.fromDoc(doc))
          .toList();
      bookings.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return bookings;
    });
  }

  @override
  Future<void> updateBookingStatus(
    String bookingId,
    BookingStatus status,
  ) async {
    final doc = await _firestore.collection('bookings').doc(bookingId).get();
    if (!doc.exists) return;

    final updateData = <String, dynamic>{
      'status': status.name,
      'updatedAt': Timestamp.now(),
    };

    switch (status) {
      case BookingStatus.accepted:
        updateData['acceptedAt'] = Timestamp.now();
        break;
      case BookingStatus.inProgress:
        updateData['startedAt'] = Timestamp.now();
        break;
      case BookingStatus.completed:
        updateData['completedAt'] = Timestamp.now();
        break;
      default:
        break;
    }

    await _firestore.collection('bookings').doc(bookingId).update(updateData);
  }

  Future<void> startJob(String bookingId) async {
    await updateBookingStatus(bookingId, BookingStatus.inProgress);
  }

  Future<void> completeJob(String bookingId) async {
    await updateBookingStatus(bookingId, BookingStatus.completed);
  }

  Future<void> cancelBooking(String bookingId) async {
    await updateBookingStatus(bookingId, BookingStatus.cancelled);
  }
}
