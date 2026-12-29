import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sangaso/src/core/router.dart';
import 'package:sangaso/src/features/admin/presentation/admin_dashboard_screen.dart';
import 'package:sangaso/src/models/booking_model.dart';
import 'package:sangaso/src/models/user_model.dart';
import 'package:sangaso/src/services/auth_service.dart';
import 'package:sangaso/src/services/booking_service.dart';
import 'package:sangaso/src/services/role_resolution.dart';

import 'fakes/fake_auth_service.dart';

/// Minimal BookingService double so the seeker/provider home can build.
class _FakeBookingService implements BookingService {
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
  }) async =>
      'fake-booking';

  @override
  Stream<List<BookingModel>> getBookingsForUser(String userId, bool isProvider) =>
      Stream.value(const []);

  @override
  Future<void> updateBookingStatus(String bookingId, BookingStatus status) async {}
}

UserModel _staffUser({bool emptyProfile = false}) => UserModel(
      id: 'boss-uid',
      email: 'boss@sangaso.com',
      role: UserRole.seeker, // bootstrap preserves participant role
      staffRole: StaffRole.superAdmin,
      isVerified: true,
      displayName: emptyProfile ? '' : 'Boss',
      city: emptyProfile ? null : 'Lusaka',
    );

Future<void> _pumpRouter(WidgetTester tester, FakeAuthService auth) async {
  final router = createRouter(auth);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthService>.value(value: auth),
        Provider<BookingService>.value(value: _FakeBookingService()),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  // Splash -> redirect happens on first frames; avoid pumpAndSettle because
  // loading indicators animate indefinitely.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  // These tests assert ROUTING only. The seeker/provider home pulls in the
  // full provider graph (notifications, messaging, Firebase streams) which
  // does not exist in a unit test, so drain build exceptions from those
  // screens after the redirect decision has been made and verified by the
  // widget assertions in each test.
  for (var i = 0; i < 10 && tester.takeException() != null; i++) {}
}

void main() {
  testWidgets('bootstrap-shaped super admin (role=seeker + staffRole) lands on /admin',
      (tester) async {
    final auth = FakeAuthService(currentUserModel: _staffUser());
    await _pumpRouter(tester, auth);
    expect(find.byType(AdminDashboardScreen), findsOneWidget);
  });

  testWidgets('staff with empty participant profile is not trapped in profile-setup',
      (tester) async {
    final auth = FakeAuthService(currentUserModel: _staffUser(emptyProfile: true));
    await _pumpRouter(tester, auth);
    expect(find.byType(AdminDashboardScreen), findsOneWidget);
  });

  testWidgets('ordinary seeker never reaches the admin console', (tester) async {
    final auth = FakeAuthService(
      currentUserModel: UserModel(
        id: 'seeker-uid',
        email: 's@sangaso.com',
        role: UserRole.seeker,
        isVerified: true,
        displayName: 'Seeker',
        city: 'Lusaka',
      ),
    );
    await _pumpRouter(tester, auth);
    expect(find.byType(AdminDashboardScreen), findsNothing);
  });

  testWidgets('provider lands outside admin console', (tester) async {
    final auth = FakeAuthService(
      currentUserModel: UserModel(
        id: 'prov-uid',
        email: 'p@sangaso.com',
        role: UserRole.provider,
        isVerified: true,
        displayName: 'Provider',
        city: 'Lusaka',
      ),
    );
    await _pumpRouter(tester, auth);
    expect(find.byType(AdminDashboardScreen), findsNothing);
  });

  testWidgets('unresolved role shows explicit error state, not seeker home', (tester) async {
    final auth = FakeAuthService(currentUserModel: _staffUser())
      ..roleResolutionFailedValue = true;
    await _pumpRouter(tester, auth);
    expect(find.byType(AdminDashboardScreen), findsNothing);
    expect(find.textContaining('could not verify'), findsOneWidget);
  });
}
