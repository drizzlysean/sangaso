import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import '../models/review_model.dart';

abstract class ReviewService {
  Future<void> addReview({
    required String bookingId,
    required String seekerId,
    required String providerId,
    required int rating,
    required String comment,
  });
  Stream<List<ReviewModel>> getReviewsForProvider(String providerId);
  Future<double> getAverageRating(String providerId);
}

class FirebaseReviewService implements ReviewService {
  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;
  final http.Client? _httpClient;
  final String _apiBase;

  FirebaseReviewService({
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
  Future<void> addReview({
    required String bookingId,
    required String seekerId,
    required String providerId,
    required int rating,
    required String comment,
  }) async {
    if (rating < 1 || rating > 5) {
      throw ArgumentError.value(
          rating, 'rating', 'Rating must be between 1 and 5.');
    }

    // Prevent duplicate reviews for the same booking (e.g. accidental
    // double-tap on Submit, or reopening the review dialog).
    final existing = await _firestore
        .collection('reviews')
        .where('bookingId', isEqualTo: bookingId)
        .limit(1)
        .get();
    if (existing.docs.isNotEmpty) {
      throw Exception('You have already reviewed this booking.');
    }

    final id = '${bookingId}_$seekerId';
    final review = ReviewModel(
      id: id,
      bookingId: bookingId,
      seekerId: seekerId,
      providerId: providerId,
      rating: rating,
      comment: comment,
      createdAt: DateTime.now(),
    );

    await _firestore.collection('reviews').doc(id).set(review.toMap());
    // Trusted idempotent notification; no client recipient; no second engine.
    await _notify(id);
  }

  @override
  Future<double> getAverageRating(String providerId) async {
    final snapshot = await _firestore
        .collection('reviews')
        .where('providerId', isEqualTo: providerId)
        .get();
    if (snapshot.docs.isEmpty) return 0.0;
    final total = snapshot.docs.fold<double>(
      0.0,
      (sum, doc) => sum + ((doc.data()['rating'] as num?)?.toDouble() ?? 0.0),
    );
    return total / snapshot.docs.length;
  }

  @override
  Stream<List<ReviewModel>> getReviewsForProvider(String providerId) {
    return _firestore
        .collection('reviews')
        .where('providerId', isEqualTo: providerId)
        .snapshots()
        .map((snapshot) {
      final reviews = snapshot.docs
          .map((doc) => ReviewModel.fromMap(doc.data()))
          .toList();
      reviews.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return reviews;
    });
  }

  Future<void> _notify(String reviewId) async {
    try {
      final auth = _authOverride ?? FirebaseAuth.instance;
      final token = await auth.currentUser?.getIdToken();
      if (token == null) return;
      final client = _httpClient ?? http.Client();
      try {
        await client.post(
          Uri.parse('$_apiBase/v1/reviews/${Uri.encodeComponent(reviewId)}/notify'),
          headers: {
            'Authorization': 'Bearer $token',
            'content-type': 'application/json',
            'Idempotency-Key': 'review-notify-$reviewId',
          },
          body: '{}',
        );
      } finally {
        if (_httpClient == null) client.close();
      }
    } catch (_) {
      // Review is already persisted; notification forwarding is best-effort.
    }
  }
}