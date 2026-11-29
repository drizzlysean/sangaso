import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Client-side Firebase Cloud Messaging integration.
///
/// Sends nothing from the app: the client only requests permission, registers
/// its token against the authenticated UID, displays foreground messages
/// in-app, and routes tapped messages. Real delivery is the trusted backend's
/// job. Payloads must stay non-sensitive: type + relatedId only.
///
/// Device tokens are stored in the owner-scoped subcollection
/// `users/{uid}/fcmTokens/{tokenId}` with an explicit schema. The document ID
/// is a deterministic SHA-256 of the token value, so re-registering the same
/// token updates one document while different installed-app instances get
/// separate documents. Tokens are never written to the user document map.
class FcmService {
  FcmService({
    FirebaseMessaging? messaging,
    FirebaseFirestore? firestore,
    Future<String?> Function()? tokenProvider,
    Stream<String>? tokenRefreshStream,
    String? platform,
  })  : _messaging = messaging,
        _firestore = firestore ?? FirebaseFirestore.instance,
        _tokenProvider = tokenProvider,
        _tokenRefreshStream = tokenRefreshStream,
        _platform = platform ?? _detectPlatform();

  final FirebaseMessaging? _messaging;
  final FirebaseFirestore _firestore;
  final Future<String?> Function()? _tokenProvider;
  final Stream<String>? _tokenRefreshStream;
  final String _platform;

  bool _initialized = false;
  String? _tokenCache;
  String? _activeUid;
  String? _lastUid;
  bool _refreshBusy = false;

  /// Compile-time override used only by isolated QA builds. Normal builds see
  /// an empty value and call FirebaseMessaging.getToken() as before.
  static const String _syntheticTokenOverride =
      String.fromEnvironment('SANGASO_FCM_SYNTHETIC_TOKEN', defaultValue: '');

  static const int _maxTokenLength = 512;
  static const List<String> _supportedPlatforms = ['android', 'ios', 'web'];

  String? get lastUid => _lastUid;

  static String _detectPlatform() {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      default:
        return 'unsupported';
    }
  }

  bool get _supportsTokenStorage => _supportedPlatforms.contains(_platform);

  bool _isValidToken(String? token) =>
      token != null && token.isNotEmpty && token.length <= _maxTokenLength;

  String _tokenDocumentId(String token) =>
      sha256.convert(utf8.encode(token)).toString();

  DocumentReference<Map<String, dynamic>> _tokenDocument(
    String uid,
    String token,
  ) {
    return _firestore
        .collection('users')
        .doc(uid)
        .collection('fcmTokens')
        .doc(_tokenDocumentId(token));
  }

  /// Android 13+ requires an explicit runtime grant. Must be requested from
  /// a contextual point (post-verification home), never on cold launch.
  Future<bool> requestPermission() async {
    final messaging = _messaging;
    if (messaging == null) return false;
    final settings = await messaging.requestPermission(
      alert: true,
      announcement: false,
      badge: true,
      carPlay: false,
      criticalAlert: false,
      provisional: false,
      sound: true,
    );
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  Future<String?> getToken() {
    if (_syntheticTokenOverride.isNotEmpty) {
      return Future<String?>.value(_syntheticTokenOverride);
    }
    final provider = _tokenProvider;
    if (provider != null) return provider();
    return _messaging?.getToken() ?? Future<String?>.value(null);
  }

  /// Registers the current token in the signed-in user's private subcollection.
  /// The deterministic document ID prevents duplicates on re-registration and
  /// keeps separate devices separate. If the token rotated for this same user,
  /// the previous document is removed in the same batch.
  Future<void> saveToken(String uid) async {
    if (uid.isEmpty || !_supportsTokenStorage) return;
    final token = await getToken();
    if (!_isValidToken(token)) return;

    final previousUid = _activeUid;
    final previousToken =
        previousUid == uid && _isValidToken(_tokenCache) ? _tokenCache : null;

    await _persistToken(uid, token!, previousToken: previousToken);

    _activeUid = uid;
    _lastUid = uid;
    _tokenCache = token;
  }

  Future<void> _persistToken(
    String uid,
    String token, {
    String? previousToken,
  }) async {
    final reference = _tokenDocument(uid, token);
    final existing = await reference.get();
    final now = FieldValue.serverTimestamp();

    final batch = _firestore.batch();
    final matchingDocument = existing.exists &&
        existing.data()?['token'] == token &&
        existing.data()?['platform'] == _platform;

    if (matchingDocument) {
      batch.update(reference, {'updatedAt': now});
    } else {
      if (existing.exists) {
        // A hash collision or an out-of-band write must not leave a stale
        // token value under this deterministic document ID.
        await reference.delete();
      }
      batch.set(reference, {
        'token': token,
        'platform': _platform,
        'createdAt': now,
        'updatedAt': now,
      });
    }

    if (_isValidToken(previousToken) &&
        previousToken != token &&
        _activeUid == uid) {
      batch.delete(_tokenDocument(uid, previousToken!));
    }

    await batch.commit();
  }

  /// Removes this installed app instance's token. Sign-out passes [lastUid]
  /// so cleanup still targets the account that registered the cached token.
  Future<void> removeToken(String uid) async {
    final token = _tokenCache;
    if (uid.isNotEmpty && _isValidToken(token)) {
      try {
        await _tokenDocument(uid, token!).delete();
      } catch (_) {
        // Token cleanup is best-effort; sign-out must still succeed.
      }
    }
    _tokenCache = null;
    if (_activeUid == uid) _activeUid = null;
  }

  /// Wires foreground display, background handling and tap routing.
  /// [onForeground] is invoked for messages received while the app is
  /// visible; the host screen decides how to surface them. [onMessageTapped]
  /// fires when a backgrounded message is opened from the tray.
  void init({
    required void Function(RemoteMessage message) onForeground,
    required void Function(RemoteMessage message) onMessageTapped,
  }) {
    if (_initialized) return;
    _initialized = true;

    final messaging = _messaging;
    if (messaging != null) {
      FirebaseMessaging.onMessage.listen(onForeground);
      FirebaseMessaging.onMessageOpenedApp.listen(onMessageTapped);
    }

    // Rotation: platform tokens can be recycled while the app is idle.
    // Re-persist the fresh token for the signed-in user and remove the old
    // one. Writes are serialized to avoid overlapping refresh batches.
    final refreshStream = _tokenRefreshStream ?? messaging?.onTokenRefresh;
    refreshStream?.listen((token) async {
      if (!_isValidToken(token) || !_supportsTokenStorage) return;
      final uid = _activeUid;
      final previousToken = _tokenCache;
      if (uid == null || _refreshBusy) return;
      _refreshBusy = true;
      try {
        await _persistToken(uid, token, previousToken: previousToken);
        _tokenCache = token;
      } catch (_) {
        // Keep the previous cached token: it may still be valid.
      } finally {
        _refreshBusy = false;
      }
    });
  }

  /// Cold-start tap: the app was launched from a notification tap, so no
  /// onMessageOpenedApp event fires. Call once after the router is ready.
  Future<void> routeInitialMessage(
    void Function(RemoteMessage message) handler,
  ) async {
    final message = await _messaging?.getInitialMessage();
    if (message != null) handler(message);
  }

  /// Platform token deletion. The Firestore document is removed first when a
  /// signed-in UID is known, so a stale server-side target is not left behind.
  Future<void> forgetToken() async {
    await removeToken(_activeUid ?? _lastUid ?? '');
    try {
      await _messaging?.deleteToken();
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  /// Caches a known token so sign-out can remove exactly that document even
  /// if the platform token rotated. Invalid values are ignored.
  void cacheToken(String? token) {
    if (_isValidToken(token)) _tokenCache = token;
  }
}

/// Top-level background handler. Runs in an isolate with no Flutter binding,
/// so it must stay free of UI work: data-only messages need no local
/// notification here; delivery is performed by a trusted backend sender.
@pragma('vm:entry-point')
Future<void> fcmBackgroundHandler(RemoteMessage message) async {
  debugPrint('Sangaso FCM background delivery: ${message.messageId}');
}
