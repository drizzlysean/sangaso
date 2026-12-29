import 'package:flutter_test/flutter_test.dart';
import 'package:sangaso/src/models/user_model.dart';
import 'package:sangaso/src/services/role_resolution.dart';

void main() {
  group('resolveStaffRole', () {
    test('super_admin claim wins over seeker document (bootstrap shape)', () {
      expect(
        resolveStaffRole(
          claims: {'role': 'super_admin', 'admin': true, 'staff': true},
          staffRoleField: 'super_admin',
          documentRoleField: 'seeker',
        ),
        StaffRole.superAdmin,
      );
    });

    test('legacy admin:true claim maps to admin', () {
      expect(resolveStaffRole(claims: {'admin': true}), StaffRole.admin);
    });

    test('claims present but empty fail closed despite stale doc staffRole', () {
      expect(
        resolveStaffRole(claims: {}, staffRoleField: 'super_admin', documentRoleField: 'admin'),
        isNull,
      );
    });

    test('staff claim values resolve for every staff role', () {
      for (final role in StaffRole.values) {
        expect(resolveStaffRole(claims: {'role': role.value}), role);
      }
    });

    test('unknown claim role is not staff', () {
      expect(resolveStaffRole(claims: {'role': 'owner'}), isNull);
    });

    test('without claims, doc staffRole decides', () {
      expect(resolveStaffRole(staffRoleField: 'moderator'), StaffRole.moderator);
      expect(resolveStaffRole(staffRoleField: 'support'), StaffRole.support);
      expect(resolveStaffRole(staffRoleField: 'operations'), StaffRole.operations);
    });

    test('without claims, staff string in doc role hydrates (no seeker collapse)', () {
      expect(resolveStaffRole(documentRoleField: 'super_admin'), StaffRole.superAdmin);
      expect(resolveStaffRole(documentRoleField: 'admin'), StaffRole.admin);
    });

    test('ordinary seeker/provider docs are never staff', () {
      expect(resolveStaffRole(claims: {}), isNull);
      expect(resolveStaffRole(documentRoleField: 'seeker'), isNull);
      expect(resolveStaffRole(documentRoleField: 'provider'), isNull);
      expect(resolveStaffRole(documentRoleField: 'banana'), isNull);
      expect(resolveStaffRole(), isNull);
    });
  });

  group('UserModel staff parsing', () {
    test('bootstrap-shaped doc (role seeker + staffRole super_admin) is staff', () {
      final user = UserModel.fromMap({
        'id': 'boss',
        'email': 'boss@sangaso.com',
        'role': 'seeker',
        'staffRole': 'super_admin',
        'isVerified': true,
        'displayName': 'Boss',
      });
      expect(user.isStaff, isTrue);
      expect(user.effectiveStaffRole, StaffRole.superAdmin);
      expect(user.role, UserRole.seeker); // participant role preserved
    });

    test('doc role super_admin does not collapse to plain seeker-only', () {
      final user = UserModel.fromMap({'id': 'x', 'email': 'x@y.z', 'role': 'super_admin'});
      expect(user.isStaff, isTrue);
      expect(user.effectiveStaffRole, StaffRole.superAdmin);
    });

    test('plain seeker doc is not staff', () {
      final user = UserModel.fromMap({'id': 'x', 'email': 'x@y.z', 'role': 'seeker'});
      expect(user.isStaff, isFalse);
      expect(user.effectiveStaffRole, isNull);
    });

    test('toMap never writes staffRole/kycApproved (client cannot mint authority)', () {
      final user = UserModel(
        id: 'x',
        email: 'x@y.z',
        role: UserRole.seeker,
        staffRole: StaffRole.superAdmin,
        kycApproved: true,
      );
      final map = user.toMap();
      expect(map.containsKey('staffRole'), isFalse);
      expect(map.containsKey('kycApproved'), isFalse);
    });

    test('kycApproved parses from document', () {
      final user = UserModel.fromMap({
        'id': 'p',
        'email': 'p@y.z',
        'role': 'provider',
        'kycApproved': true,
      });
      expect(user.kycApproved, isTrue);
    });
  });

  group('permissionsFor mirrors backend matrix', () {
    test('users.roles is super-admin only', () {
      for (final role in StaffRole.values) {
        expect(permissionsFor(role).contains('users.roles'), role == StaffRole.superAdmin);
      }
    });

    test('moderator can moderate reviews but not users', () {
      final perms = permissionsFor(StaffRole.moderator);
      expect(perms.contains('reviews.moderate'), isTrue);
      expect(perms.contains('users.moderate'), isFalse);
      expect(perms.contains('users.read'), isFalse);
    });

    test('support can read users but cannot moderate', () {
      final perms = permissionsFor(StaffRole.support);
      expect(perms.contains('users.read'), isTrue);
      expect(perms.contains('users.moderate'), isFalse);
    });

    test('StaffContext.fromJson parses backend context', () {
      final ctx = StaffContext.fromJson({
        'uid': 'u1',
        'email': 'a@b.c',
        'role': 'moderator',
        'permissions': ['overview.read', 'reviews.read'],
      });
      expect(ctx.role, StaffRole.moderator);
      expect(ctx.can('reviews.read'), isTrue);
      expect(ctx.can('users.read'), isFalse);
    });
  });
}
