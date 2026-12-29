import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../features/admin/presentation/admin_dashboard_screen.dart';
import '../features/auth/presentation/01_welcome_screen.dart';
import '../features/auth/presentation/login_screen.dart';
import '../features/auth/presentation/signup_screen.dart';
import '../features/auth/presentation/splash_screen.dart';
import '../features/auth/presentation/verify_email_screen.dart';
import '../features/booking/presentation/booking_details_screen.dart';
import '../features/booking/presentation/booking_screen.dart';
import '../features/booking/presentation/bookings_list_screen.dart';
import '../features/home/presentation/home_screen.dart';
import '../features/messaging/presentation/chat_screen.dart';
import '../features/notifications/presentation/notifications_screen.dart';
import '../features/profile/presentation/add_edit_service_screen.dart';
import '../features/profile/presentation/my_services_screen.dart';
import '../features/profile/presentation/profile_screen.dart';
import '../features/profile/presentation/profile_setup_screen.dart';
import '../features/profile/presentation/provider_profile_screen.dart';
import '../features/search/presentation/search_screen.dart';
import '../features/search/presentation/service_details_screen.dart';
import '../services/auth_service.dart';
import '../widgets/main_shell.dart';

GoRouter createRouter(AuthService authService) {
  return GoRouter(
    initialLocation: '/',
    refreshListenable: authService,
    redirect: (context, state) {
      final user = authService.currentUserModel;
      final path = state.uri.toString();

      final isWelcome = path == '/welcome';
      final isAuthPath = path == '/login' || path == '/signup' || isWelcome;
      final isSplash = path == '/';
      final isVerifying = path == '/verify-email';

      if (!authService.isInitialized) {
        return isSplash ? null : '/';
      }

      // Signed in but profile/role unresolved: explicit error state, never
      // a silent signed-out or seeker fall-through.
      if (authService.roleResolutionFailed) {
        return path == '/role-error' ? null : '/role-error';
      }

if (user == null) {
      if (isSplash) return '/welcome';
      if (isAuthPath) return null;
      return '/welcome';
    }

    // Staff authority (claims/staffRole/backend context), NOT the
    // participant role string alone. Bootstrap keeps role='seeker' for
    // staff; claims/staffRole decide. See role_resolution.dart.
    final isStaff = user.isStaff || authService.staffContext != null;

    if (!user.isVerified) {
      if (isVerifying) return null;
      return '/verify-email';
    }

    if (user.isBanned || user.isSuspended) {
      return path == '/access-denied' ? null : '/access-denied';
    }

    // Onboarding guard: verified users with incomplete profiles are routed
    // to profile setup once. Completed profiles pass straight through, so
    // returning users are never forced to redo onboarding. Guarding the
    // setup path itself prevents a redirect loop.
    final isProfileSetup = path == '/profile-setup';
    final displayName = user.displayName ?? '';
    final city = user.city ?? '';
    // Staff are exempt: their participant profile may legitimately omit
    // displayName/city, and trapping them in setup lost the admin landing.
    if (!isStaff && (displayName.isEmpty || city.isEmpty) && !isProfileSetup) {
      return '/profile-setup';
    }

    // Admin routes require staff authority; the backend enforces the same
    // boundary server-side on every /v1/admin call.
    if (path.startsWith('/admin') && !isStaff) {
      return '/home';
    }

    if (isAuthPath || isSplash || isVerifying) {
        if (isStaff) return '/admin';
        return '/home';
      }

      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const SplashScreen()),
      GoRoute(path: '/welcome', builder: (context, state) => const WelcomeScreen()),
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(path: '/signup', builder: (context, state) => const SignUpScreen()),
      GoRoute(path: '/verify-email', builder: (context, state) => const VerifyEmailScreen()),
      GoRoute(path: '/profile-setup', builder: (context, state) => const ProfileSetupScreen()),
      GoRoute(path: '/admin', builder: (context, state) => const AdminDashboardScreen()),
      GoRoute(
        path: '/role-error',
        builder: (context, state) => Scaffold(
          appBar: AppBar(title: const Text('Account unavailable')),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'We could not verify your account details. Please retry, or sign out and sign in again.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () => context.read<AuthService>().refreshRoleContext(),
                    child: const Text('Retry'),
                  ),
                  TextButton(
                    onPressed: () async {
                      await context.read<AuthService>().signOut();
                      if (context.mounted) context.go('/welcome');
                    },
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/access-denied',
        builder: (context, state) => Scaffold(
          appBar: AppBar(title: const Text('Account unavailable')),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'This account is banned or suspended. Contact Sangaso support for assistance.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),

      // Shell with bottom navigation
      ShellRoute(
        builder: (context, state, child) => MainShell(child: child),
        routes: [
          GoRoute(path: '/home', builder: (context, state) => const HomeScreen()),
          GoRoute(
            path: '/search',
            builder: (context, state) =>
                SearchScreen(initialCategory: state.uri.queryParameters['category']),
          ),
          GoRoute(path: '/bookings', builder: (context, state) => const BookingsListScreen()),
          GoRoute(path: '/notifications', builder: (context, state) => const NotificationsScreen()),
          GoRoute(path: '/profile', builder: (context, state) => const ProfileScreen()),
        ],
      ),

      // Detail routes (no shell)
      GoRoute(path: '/service/:id', builder: (context, state) => ServiceDetailsScreen(serviceId: state.pathParameters['id']!)),
      GoRoute(path: '/provider/:id', builder: (context, state) => ProviderProfileScreen(userId: state.pathParameters['id']!)),
      GoRoute(path: '/profile/edit', builder: (context, state) => const ProfileSetupScreen(isEditing: true)),
      GoRoute(path: '/services', builder: (context, state) => const MyServicesScreen()),
      GoRoute(path: '/services/add', builder: (context, state) => const AddEditServiceScreen()),
      GoRoute(path: '/services/edit/:id', builder: (context, state) => AddEditServiceScreen(serviceId: state.pathParameters['id']!)),
      GoRoute(
        path: '/book/:providerId',
        builder: (context, state) => BookingScreen(
          providerId: state.pathParameters['providerId']!,
          serviceId: state.uri.queryParameters['serviceId'],
        ),
      ),
      GoRoute(path: '/chat/:bookingId', builder: (context, state) => ChatScreen(bookingId: state.pathParameters['bookingId']!)),
      GoRoute(path: '/booking/:id', builder: (context, state) => BookingDetailsScreen(bookingId: state.pathParameters['id']!)),
    ],
  );
}
