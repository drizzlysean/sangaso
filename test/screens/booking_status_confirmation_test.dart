import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sangaso/src/features/booking/presentation/booking_status_confirmation.dart';
import 'package:sangaso/src/models/booking_model.dart';
import 'package:sangaso/src/services/booking_service.dart';

class RecordingBookingService implements BookingService {
  int updateCalls = 0;
  final List<BookingStatus> statuses = [];
  Object? error;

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
    throw UnimplementedError('not used by these tests');
  }

  @override
  Stream<List<BookingModel>> getBookingsForUser(String userId, bool isProvider) =>
      const Stream.empty();

  @override
  Future<void> updateBookingStatus(String bookingId, BookingStatus status) async {
    updateCalls++;
    statuses.add(status);
    if (error != null) throw error!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget buildHarness(RecordingBookingService service) {
    return MultiProvider(
      providers: [Provider<BookingService>.value(value: service)],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text('booking-details-page'),
                ElevatedButton(
                  onPressed: () => confirmBookingStatusUpdate(
                    context: context,
                    bookingId: 'booking-1',
                    status: BookingStatus.accepted,
                    message: 'Accept this booking?',
                  ),
                  child: const Text('Open confirmation'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> openDialog(WidgetTester tester) async {
    await tester.tap(find.text('Open confirmation'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  }

  group('Booking status confirmation flow', () {
    testWidgets('confirm closes only the dialog and updates once',
        (tester) async {
      final service = RecordingBookingService();
      await tester.pumpWidget(buildHarness(service));

      await openDialog(tester);
      expect(find.text('Accept this booking?'), findsOneWidget);
      expect(service.updateCalls, 0);

      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('booking-details-page'), findsOneWidget);
      expect(service.updateCalls, 1);
      expect(service.statuses, [BookingStatus.accepted]);
      expect(find.text('Updated to accepted'), findsOneWidget);
    });

    testWidgets('cancel closes the dialog without updating and leaves the page usable',
        (tester) async {
      final service = RecordingBookingService();
      await tester.pumpWidget(buildHarness(service));

      await openDialog(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('booking-details-page'), findsOneWidget);
      expect(service.updateCalls, 0);

      // The underlying page is still interactive after cancellation.
      await openDialog(tester);
      expect(service.updateCalls, 0);
    });

    testWidgets('failed status update surfaces an error and preserves the page',
        (tester) async {
      final service = RecordingBookingService()
        ..error = StateError('simulated write failure');
      await tester.pumpWidget(buildHarness(service));

      await openDialog(tester);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('booking-details-page'), findsOneWidget);
      expect(service.updateCalls, 1);
      expect(
        find.textContaining('Error: '),
        findsWidgets,
      );
    });
  });
}
