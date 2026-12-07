import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sangaso/src/models/booking_model.dart';
import 'package:sangaso/src/services/booking_service.dart';

const _apiBase = 'https://api.test';

http.Response _json(Object body, int status) => http.Response(
      jsonEncode(body),
      status,
      headers: const {'content-type': 'application/json'},
    );

FirebaseBookingService _service({
  required http.Client client,
  FakeFirebaseFirestore? firestore,
  Future<String?> Function()? tokenProvider,
}) {
  return FirebaseBookingService(
    firestore: firestore ?? FakeFirebaseFirestore(),
    httpClient: client,
    apiBase: _apiBase,
    tokenProvider: tokenProvider ?? () async => 'token-abc',
  );
}

Future<String> _create(FirebaseBookingService service,
    {String address = '12 Nakonde Road'}) {
  return service.createBooking(
    seekerId: 'seeker-1',
    providerId: 'provider-1',
    serviceType: 'Plumbing',
    scheduledTime: DateTime.utc(2026, 10, 20, 7, 30),
    address: address,
    price: 250,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FirebaseBookingService (trusted API)', () {
    test('createBooking posts a server-authoritative payload', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return _json(
          {'bookingId': 'server-booking-1', 'created': true, 'status': 'requested'},
          201,
        );
      });

      final id = await _create(_service(client: client));

      expect(id, 'server-booking-1');
      expect(requests, hasLength(1));

      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.toString(), '$_apiBase/v1/bookings');
      expect(request.headers['Authorization'], 'Bearer token-abc');
      expect(
        request.headers['Idempotency-Key'],
        matches(RegExp(r'^booking-create-[0-9a-f-]{36}$')),
      );

      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['seekerId'], 'seeker-1');
      expect(body['providerId'], 'provider-1');
      expect(body['serviceType'], 'Plumbing');
      expect(body['address'], '12 Nakonde Road');
      expect(body['price'], 250);
      expect(body['scheduledTime'], '2026-10-20T07:30:00.000Z');
      // Display names and contacts are derived server-side, never sent.
      expect(body.containsKey('seekerName'), isFalse);
      expect(body.containsKey('providerName'), isFalse);
      expect(body.containsKey('seekerPhone'), isFalse);
    });

    test('identical retries reuse the same deterministic key and booking', () async {
      final requests = <http.Request>[];
      var call = 0;
      final client = MockClient((request) async {
        requests.add(request);
        call += 1;
        return call == 1
            ? _json({'bookingId': 'server-booking-1', 'created': true}, 201)
            : _json({'bookingId': 'server-booking-1', 'created': false}, 200);
      });

      final service = _service(client: client);
      final first = await _create(service);
      final second = await _create(service);

      expect(first, second);
      expect(requests[0].headers['Idempotency-Key'],
          requests[1].headers['Idempotency-Key']);
      expect(call, 2);
    });

    test('a different slot uses a different key', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return _json({'bookingId': 'server-booking-1', 'created': true}, 201);
      });

      final service = _service(client: client);
      await _create(service, address: '12 Nakonde Road');
      await _create(service, address: '99 Another Road');

      expect(requests[0].headers['Idempotency-Key'],
          isNot(requests[1].headers['Idempotency-Key']));
    });

    test('createBooking surfaces the server error message', () async {
      final client = MockClient((request) async => _json(
            {
              'error': {
                'code': 'conflict',
                'message': 'That slot is no longer available.',
              }
            },
            409,
          ));

      await expectLater(
        _create(_service(client: client)),
        throwsA(isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('no longer available'),
        )),
      );
    });

    test('createBooking refuses to call the API without a signed-in user',
        () async {
      var called = false;
      final client = MockClient((request) async {
        called = true;
        return _json({'bookingId': 'never'}, 201);
      });

      await expectLater(
        _create(_service(client: client, tokenProvider: () async => null)),
        throwsA(isA<StateError>()),
      );
      expect(called, isFalse);
    });

    test('updateBookingStatus posts the trusted transition', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return _json({'bookingId': 'booking-1', 'status': 'accepted'}, 200);
      });

      await _service(client: client)
          .updateBookingStatus('booking-1', BookingStatus.accepted);

      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/v1/bookings/booking-1/status');
      expect(request.headers['Authorization'], 'Bearer token-abc');
      expect(request.headers['Idempotency-Key'],
          'booking-status-booking-1-accepted');
      expect(jsonDecode(request.body), {'status': 'accepted'});
    });

    test('updateBookingStatus surfaces an invalid transition', () async {
      final client = MockClient((request) async => _json(
            {
              'error': {
                'code': 'conflict',
                'message': 'That status change is not allowed from the current state.',
              }
            },
            409,
          ));

      await expectLater(
        _service(client: client)
            .updateBookingStatus('booking-1', BookingStatus.completed),
        throwsA(isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('not allowed'),
        )),
      );
    });
  });

  group('FirebaseBookingService (Firestore reads)', () {
    late FakeFirebaseFirestore firestore;

    setUp(() {
      firestore = FakeFirebaseFirestore();
    });

    test('legacy bookings without service references remain readable', () async {
      await firestore.collection('bookings').doc('legacy-1').set({
        'id': 'legacy-1',
        'seekerId': 'seeker-1',
        'providerId': 'provider-1',
        'serviceType': 'Plumbing',
        'scheduledTime': Timestamp.fromDate(DateTime(2026, 10, 20, 9, 30)),
        'address': '12 Nakonde Road',
        'price': 1000,
        'status': 'requested',
        'createdAt': Timestamp.fromDate(DateTime(2026, 1, 1)),
      });
      final booking = BookingModel.fromMap(
          (await firestore.collection('bookings').doc('legacy-1').get())
              .data()!);
      expect(booking.serviceId, isNull);
      expect(booking.serviceName, isNull);
      expect(booking.price, 1000);
    });

    test('getBookingsForUser returns seeker bookings newest first', () async {
      Future<void> seed(String id, DateTime createdAt) {
        return firestore.collection('bookings').doc(id).set({
          'id': id,
          'seekerId': 'seeker-1',
          'providerId': 'provider-1',
          'serviceType': 'Plumbing',
          'scheduledTime': Timestamp.fromDate(DateTime(2026, 10, 21, 10)),
          'address': '12 Nakonde Road',
          'price': 250,
          'status': 'requested',
          'createdAt': Timestamp.fromDate(createdAt),
        });
      }

      await seed('first', DateTime(2026, 10, 1));
      await seed('second', DateTime(2026, 10, 2));

      final service = _service(
        client: MockClient((request) async => _json({}, 200)),
        firestore: firestore,
      );
      final bookings =
          await service.getBookingsForUser('seeker-1', false).first;

      expect(bookings.map((booking) => booking.id), ['second', 'first']);
    });

    test('getBookingsForUser scopes provider bookings by providerId', () async {
      await firestore.collection('bookings').doc('provider-booking').set({
        'id': 'provider-booking',
        'seekerId': 'other-seeker',
        'providerId': 'provider-1',
        'serviceType': 'Plumbing',
        'scheduledTime': Timestamp.fromDate(DateTime(2026, 10, 21, 10)),
        'address': '12 Nakonde Road',
        'price': 250,
        'status': 'requested',
        'createdAt': Timestamp.fromDate(DateTime(2026, 10, 1)),
      });

      final service = _service(
        client: MockClient((request) async => _json({}, 200)),
        firestore: firestore,
      );
      final bookings =
          await service.getBookingsForUser('provider-1', true).first;

      expect(bookings.map((booking) => booking.id), ['provider-booking']);
    });
  });
}
