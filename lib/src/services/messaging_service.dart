import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../models/message_model.dart';

abstract class MessagingService {
  Stream<List<MessageModel>> getMessages(String bookingId);
  Future<void> sendMessage({
    required String bookingId,
    required String senderId,
    required String text,
    String? imageUrl,
  });
}

class SenderNotAllowedException implements Exception {
  final String bookingId;
  final String senderId;
  const SenderNotAllowedException(this.bookingId, this.senderId);

  @override
  String toString() =>
      'Sender is not a participant in this conversation (booking: '
      '$bookingId).';
}

class FirebaseMessagingService implements MessagingService {
  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;
  final http.Client? _httpClient;
  final String _apiBase;
  final _uuid = const Uuid();

  FirebaseMessagingService({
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
  Stream<List<MessageModel>> getMessages(String bookingId) {
    return _firestore
        .collection('bookings')
        .doc(bookingId)
        .collection('messages')
        .orderBy('timestamp', descending: true)
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map((doc) => MessageModel.fromDoc(doc))
              .toList(),
        );
  }

  @override
  Future<void> sendMessage({
    required String bookingId,
    required String senderId,
    required String text,
    String? imageUrl,
  }) async {
    if (text.trim().isEmpty && imageUrl == null) {
      throw ArgumentError('A message needs text or an image before sending.');
    }

    // The booking is readable only by its participants; Rules independently
    // enforce that senderId and receiverId are the two booking participants.
    final bookingDoc =
        await _firestore.collection('bookings').doc(bookingId).get();
    if (!bookingDoc.exists) {
      throw StateError('Booking $bookingId does not exist.');
    }
    final data = bookingDoc.data()!;
    final seekerId = data['seekerId'] as String?;
    final providerId = data['providerId'] as String?;
    if (senderId.isEmpty ||
        (senderId != seekerId && senderId != providerId)) {
      throw SenderNotAllowedException(bookingId, senderId);
    }
    final receiverId = senderId == seekerId ? providerId : seekerId;
    if (receiverId == null || receiverId.isEmpty) {
      throw StateError('Booking $bookingId has no message recipient.');
    }

    final message = MessageModel(
      id: _uuid.v4(),
      bookingId: bookingId,
      senderId: senderId,
      receiverId: receiverId,
      text: text,
      imageUrl: imageUrl,
      timestamp: DateTime.now(),
    );

    await _firestore
        .collection('bookings')
        .doc(bookingId)
        .collection('messages')
        .doc(message.id)
        .set(message.toMap());
    // Trusted idempotent notification; no client recipient; no second engine.
    await _notify(message.id, bookingId);
  }

  Future<void> _notify(String messageId, String bookingId) async {
    try {
      final auth = _authOverride ?? FirebaseAuth.instance;
      final token = await auth.currentUser?.getIdToken();
      if (token == null) return;
      final client = _httpClient ?? http.Client();
      try {
        await client.post(
          Uri.parse('$_apiBase/v1/messages/${Uri.encodeComponent(messageId)}/notify'),
          headers: {
            'Authorization': 'Bearer $token',
            'content-type': 'application/json',
            'Idempotency-Key': 'message-notify-$messageId',
          },
          body: '{"bookingId":"${Uri.encodeComponent(bookingId)}"}',
        );
      } finally {
        if (_httpClient == null) client.close();
      }
    } catch (_) {
      // Message is already persisted; notification forwarding is best-effort.
    }
  }
}