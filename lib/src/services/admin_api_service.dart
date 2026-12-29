import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'role_resolution.dart';

/// Failure from the trusted admin API. [statusCode] is the HTTP status
/// (0 = transport failure). Messages never echo tokens or secrets.
class AdminApiException implements Exception {
  AdminApiException(this.message, {this.statusCode = 0});
  final String message;
  final int statusCode;
  @override
  String toString() => message;
}

/// Client for the existing trusted backend admin API
/// (`https://api.sangaso.com/v1/admin/*`). All privileged operations go
/// through here so they are permission-checked and audited server-side;
/// no direct-Firestore admin reads/writes, no Admin SDK credentials.
class AdminApiService {
  AdminApiService({FirebaseAuth? auth, http.Client? client, String? baseUrl})
      : _auth = auth,
        _client = client ?? http.Client(),
        _baseUrl = (baseUrl ?? 'https://api.sangaso.com').replaceAll(RegExp(r'/+$'), '');

  // Resolved lazily so test doubles can override endpoints without a
  // Firebase app. Production always passes through the real instance.
  final FirebaseAuth? _auth;
  FirebaseAuth get _firebaseAuth => _auth ?? FirebaseAuth.instance;
  final http.Client _client;
  final String _baseUrl;
  static const _uuid = Uuid();

  Future<Map<String, dynamic>> _get(String path, [Map<String, String>? query]) async {
    final token = await _firebaseAuth.currentUser?.getIdToken();
    if (token == null) throw AdminApiException('Not signed in.', statusCode: 401);
    final uri = Uri.parse('$_baseUrl$path').replace(queryParameters: query);
    http.Response resp;
    try {
      resp = await _client.get(uri, headers: {
        'Authorization': 'Bearer $token',
        'accept': 'application/json',
      });
    } catch (_) {
      throw AdminApiException('Network error. Check your connection and retry.');
    }
    return _decode(resp);
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final token = await _firebaseAuth.currentUser?.getIdToken();
    if (token == null) throw AdminApiException('Not signed in.', statusCode: 401);
    http.Response resp;
    try {
      resp = await _client.post(
        Uri.parse('$_baseUrl$path'),
        headers: {
          'Authorization': 'Bearer $token',
          'content-type': 'application/json',
          // Backend idempotency guard: safe retries never double-apply.
          'Idempotency-Key': _uuid.v4(),
        },
        body: jsonEncode(body),
      );
    } catch (_) {
      throw AdminApiException('Network error. Check your connection and retry.');
    }
    return _decode(resp);
  }

  Map<String, dynamic> _decode(http.Response resp) {
    Map<String, dynamic> decoded = {};
    try {
      final raw = jsonDecode(resp.body);
      if (raw is Map<String, dynamic>) decoded = raw;
    } catch (_) {/* non-JSON error body */}
    if (resp.statusCode >= 200 && resp.statusCode < 300) return decoded;
    final serverError = decoded['error']?.toString();
    final fallback = switch (resp.statusCode) {
      401 => 'Session expired. Sign in again.',
      403 => 'You do not have permission for this action.',
      404 => 'Not found.',
      409 => 'This action was already applied or conflicts with current data.',
      429 => 'Too many requests. Wait a moment and retry.',
      _ => 'Request failed (${resp.statusCode}).',
    };
    throw AdminApiException(serverError ?? fallback, statusCode: resp.statusCode);
  }

  List<Map<String, dynamic>> _rows(Map<String, dynamic> json, String key) {
    final raw = json[key];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
        .toList();
  }

  // ── Context / overview ──────────────────────────────────────────────
  Future<StaffContext> fetchContext() async =>
      StaffContext.fromJson(await _get('/v1/admin/context'));

  Future<Map<String, dynamic>> fetchOverview() => _get('/v1/admin/overview');

  // ── Users ───────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> searchUsers(String query, {int limit = 100}) async {
    final json = await _get('/v1/admin/users', {
      'query': query,
      'limit': '$limit',
    });
    return _rows(json, 'users');
  }

  Future<Map<String, dynamic>> fetchUserDetail(String uid) =>
      _get('/v1/admin/users/$uid');

  /// Moderate a user. At least one change flag must be set; [reason] is
  /// required by the UI for significant actions and stored in the audit log.
  Future<void> moderateUser(
    String uid, {
    bool? isBanned,
    bool? isSuspended,
    bool? kycApproved,
    bool? isVerified,
    String? reason,
  }) async {
    final body = <String, dynamic>{
      if (isBanned != null) 'isBanned': isBanned,
      if (isSuspended != null) 'isSuspended': isSuspended,
      if (kycApproved != null) 'kycApproved': kycApproved,
      if (isVerified != null) 'isVerified': isVerified,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    };
    await _post('/v1/admin/users/$uid/moderate', body);
  }

  /// Assign/remove a staff role (super-admin only, enforced server-side).
  /// [role] is a backend wire value: a staff role, or `seeker`/`provider`/
  /// `none` to remove staff authority.
  Future<void> setUserRole(String uid, String role, {String? reason}) async {
    await _post('/v1/admin/users/$uid/role', {
      'role': role,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
  }

  // ── Services ────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> fetchServices({
    String query = '',
    String? category,
    bool? active,
    int limit = 100,
  }) async {
    final json = await _get('/v1/admin/services', {
      if (query.isNotEmpty) 'query': query,
      if (category != null && category != 'all') 'category': category,
      if (active != null) 'active': '$active',
      'limit': '$limit',
    });
    return _rows(json, 'services');
  }

  Future<void> setServiceActive(String id, bool active, {String? reason}) async {
    await _post('/v1/admin/services/$id/active', {
      'active': active,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
  }

  // ── Bookings ────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> fetchBookings({
    String? status,
    String query = '',
    int limit = 100,
  }) async {
    final json = await _get('/v1/admin/bookings', {
      if (status != null && status != 'all') 'status': status,
      if (query.isNotEmpty) 'query': query,
      'limit': '$limit',
    });
    return _rows(json, 'bookings');
  }

  Future<void> cancelBooking(String id, String reason) async {
    await _post('/v1/admin/bookings/$id/cancel', {'reason': reason.trim()});
  }

  // ── Reviews ─────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> fetchReviews({String query = '', int limit = 100}) async {
    final json = await _get('/v1/admin/reviews', {
      if (query.isNotEmpty) 'query': query,
      'limit': '$limit',
    });
    return _rows(json, 'reviews');
  }

  /// Hide/restore a review. Backend requires a reason (min 3 chars).
  Future<void> moderateReview(String id, {required bool hidden, required String reason}) async {
    await _post('/v1/admin/reviews/$id/moderate', {
      'hidden': hidden,
      'reason': reason.trim(),
    });
  }

  // ── Reports ─────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> fetchReports(String status, {int limit = 100}) async {
    final json = await _get('/v1/admin/reports', {'status': status, 'limit': '$limit'});
    return _rows(json, 'reports');
  }

  Future<void> resolveReport(String id, String decision, String note) async {
    await _post('/v1/admin/reports/$id/resolve', {
      'decision': decision,
      'note': note.trim(),
    });
  }

  // ── Notifications / announcements ───────────────────────────────────
  Future<List<Map<String, dynamic>>> fetchNotifications() async {
    final json = await _get('/v1/admin/notifications');
    return _rows(json, 'notifications');
  }

  /// Send an announcement through the existing outbox/FCM pipeline.
  /// Returns the backend-reported recipient count (matched recipients).
  Future<int> sendNotification({
    required String audience,
    String? uid,
    required String title,
    required String message,
    String type = 'announcement',
  }) async {
    final json = await _post('/v1/admin/notifications/send', {
      'audience': audience,
      if (uid != null && uid.trim().isNotEmpty) 'uid': uid.trim(),
      'title': title.trim(),
      'message': message.trim(),
      'type': type,
      'requestId': 'app-${_uuid.v4()}',
    });
    final recipients = json['recipients'];
    return recipients is num ? recipients.toInt() : 0;
  }

  // ── Staff & audit ───────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> fetchAdmins() async {
    final json = await _get('/v1/admin/admins');
    return _rows(json, 'admins');
  }

  Future<List<Map<String, dynamic>>> fetchAudit({int limit = 200}) async {
    final json = await _get('/v1/admin/audit', {'limit': '$limit'});
    return _rows(json, 'logs');
  }
}
