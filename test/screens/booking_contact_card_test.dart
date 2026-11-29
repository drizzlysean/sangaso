import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sangaso/src/features/booking/presentation/booking_details_screen.dart';
import 'package:sangaso/src/models/booking_model.dart';

BookingModel buildBooking({String? seekerPhone}) {
  return BookingModel(
    id: 'booking-1',
    seekerId: 'seeker-1',
    providerId: 'provider-1',
    serviceType: 'Cleaning',
    scheduledTime: DateTime(2026, 11, 30, 9),
    address: 'QA Test Address 1',
    price: 250,
    status: BookingStatus.requested,
    createdAt: DateTime(2026, 11, 29),
    seekerName: 'Demo Seeker',
    seekerPhone: seekerPhone,
    providerName: 'Sangaso Demo Provider',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpCard(WidgetTester tester, {String? seekerPhone}) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BookingContactCard(
            booking: buildBooking(seekerPhone: seekerPhone),
            isProvider: true,
          ),
        ),
      ),
    );
  }

  testWidgets('normal booking without phone fields exposes Message but not Call',
      (tester) async {
    await pumpCard(tester);

    expect(find.text('Message'), findsOneWidget);
    expect(find.text('Call'), findsNothing);
  });

  testWidgets('empty phone field does not expose Call', (tester) async {
    await pumpCard(tester, seekerPhone: '   ');

    expect(find.text('Message'), findsOneWidget);
    expect(find.text('Call'), findsNothing);
  });

  testWidgets('Call appears only when a usable phone field exists',
      (tester) async {
    await pumpCard(tester, seekerPhone: '+15550000001');

    expect(find.text('Message'), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
  });
}
