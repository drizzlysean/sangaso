import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../models/booking_model.dart';

/// Deterministic identifier namespace shared with the backend (`bookingIdFor`).
const String _uuidUrlNamespace = '6ba7b811-9dad-11d1-80b4-00c04fd430c8';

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
  final Future<String?> Function()? _tokenProvider;

  FirebaseBookingService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    http.Client? httpClient,
    String apiBase = 'https://api.sangaso.com',
    Future<String?> Function()? tokenProvider,
  })  : _firestoreOverride = firestore,
        _authOverride = auth,
        _httpClient = httpClient,
        _apiBase = apiBase,
        _tokenProvider = tokenProvider;

  FirebaseFirestore get _firestore =>
      _firestoreOverride ?? FirebaseFirestore.instance;

  /// Creates the booking through the trusted API.
  ///
  /// The backend derives the seeker and both display names from persisted
  /// records, enforces the active-booking rule and writes the provider
  /// notification in the same transaction. The identifier is deterministic for
  /// (seeker, provider, slot, address), so a retried submission maps onto the
  /// same booking instead of creating a duplicate.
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
    final token = await _requireIdToken();

    final fingerprint =
        '$seekerId|$providerId|${scheduledTime.toUtc().millisecondsSinceEpoch}|${address.trim().toLowerCase()}';
    final requestId =
        const Uuid().v5(_uuidUrlNamespace, fingerprint);

    final body = <String, dynamic>{
      'seekerId': seekerId,
      'providerId': providerId,
      'serviceType': serviceType,
      'scheduledTime': scheduledTime.toUtc().toIso8601String(),
      'address': address.trim(),
      'price': price,
      if (serviceId != null && serviceId.isNotEmpty) 'serviceId': serviceId,
      if (serviceName != null && serviceName.isNotEmpty)
        'serviceName': serviceName,
      if (specialInstructions != null && specialInstructions.trim().isNotEmpty)
        'specialInstructions': specialInstructions.trim(),
    };

    final payload = await _post(
      '/v1/bookings',
      token: token,
      body: body,
      idempotencyKey: 'booking-create-$requestId',
    );

    final bookingId = payload['bookingId'];
    if (bookingId is! String || bookingId.isEmpty) {
      throw StateError('The booking could not be confirmed. Please try again.');
    }
    return bookingId;
  }

  /// Applies a lifecycle transition through the trusted API.
  ///
  /// The server re-reads the booking, verifies the caller is a participant and
  /// enforces the same transition table as the security rules, so the client
  /// never writes lifecycle fields directly.
  @override
  Future<void> updateBookingStatus(
    String bookingId,
    BookingStatus status,
  ) async {
    final token = await _requireIdToken();
    await _post(
      '/v1/bookings/${Uri.encodeComponent(bookingId)}/status',
      token: token,
      body: <String, dynamic>{'status': status.name},
      idempotencyKey: 'booking-status-$bookingId-${status.name}',
    );
  }

  Future<String?> _idToken() async {
    try {
      final provider = _tokenProvider;
      if (provider != null) return await provider();
      final auth = _authOverride ?? FirebaseAuth.instance;
      return await auth.currentUser?.getIdToken();
    } catch (_) {
      return null;
    }
  }

  Future<String> _requireIdToken() async {
    final token = await _idToken();
    if (token == null || token.isEmpty) {
      throw StateError('You need to be signed in to continue.');
    }
    return token;
  }

  Future<Map<String, dynamic>> _post(
    String path, {
    required String token,
    required Map<String, dynamic> body,
    required String idempotencyKey,
  }) async {
    final client = _httpClient ?? http.Client();
    try {
      final response = await client
          .post(
            Uri.parse('$_apiBase$path'),
            headers: <String, String>{
              'Authorization': 'Bearer $token',
              'content-type': 'application/json',
              'Idempotency-Key': idempotencyKey,
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 25));

      final decoded = _decode(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return decoded;
      }
      throw StateError(_errorMessage(decoded, response.statusCode));
    } on StateError {
      rethrow;
    } catch (_) {
      throw StateError(
        'The service is unavailable. Please check your connection and try again.',
      );
    } finally {
      if (_httpClient == null) client.close();
    }
  }

  Map<String, dynamic> _decode(String raw) {
    if (raw.trim().isEmpty) return const <String, dynamic>{};
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
    return const <String, dynamic>{};
  }

  String _errorMessage(Map<String, dynamic> body, int statusCode) {
    final error = body['error'];
    if (error is Map) {
      final message = error['message'];
      if (message is String && message.trim().isNotEmpty) {
        return message.trim();
      }
    }
    return 'The request failed ($statusCode). Please try again.';
  }

  /// Realtime booking history stays on Firestore; only writes are trusted.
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

  Future<void> startJob(String bookingId) async {
    await updateBookingStatus(bookingId, BookingStatus.inProgress);
  }

  Future<void> completeJob(String bookingId) async {
    await updateBookingStatus(bookingId, BookingStatus.completed);
  }

  /// Only exposed for a `requested` booking; the server rejects anything else.
  Future<void> cancelBooking(String bookingId) async {
    await updateBookingStatus(bookingId, BookingStatus.cancelled);
  }
}
