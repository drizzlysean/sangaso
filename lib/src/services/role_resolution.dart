/// Authoritative staff-role resolution for the Sangaso app.
///
/// Mirrors the backend (`backend-api/src/domain/roles.ts`): live Firebase
/// custom claims are the authority, then the server-maintained
/// `users.staffRole` field. The app-facing `users.role` string
/// (`seeker`/`provider`) is a participant role and is never treated as
/// proof of staff access on its own — except the legacy exact value
/// `admin`, which the Functions role endpoint historically wrote and which
/// the backend itself maps to the `admin` staff role.
library;

/// Staff roles recognised by the Sangaso backend.
enum StaffRole {
  superAdmin('super_admin'),
  admin('admin'),
  moderator('moderator'),
  support('support'),
  operations('operations');

  const StaffRole(this.value);

  /// Backend wire value.
  final String value;

  static StaffRole? fromValue(Object? value) {
    if (value is! String) return null;
    for (final role in StaffRole.values) {
      if (role.value == value) return role;
    }
    return null;
  }
}

/// Permission matrix mirrored from `backend-api/src/domain/roles.ts`.
/// The backend enforces every permission server-side; this map only drives
/// which controls the UI shows.
const Map<String, List<StaffRole>> kStaffPermissions = {
  'overview.read': StaffRole.values,
  'users.read': [StaffRole.superAdmin, StaffRole.admin, StaffRole.support],
  'users.moderate': [StaffRole.superAdmin, StaffRole.admin],
  'users.auth': [StaffRole.superAdmin, StaffRole.admin, StaffRole.support],
  'users.roles': [StaffRole.superAdmin],
  'services.read': [
    StaffRole.superAdmin,
    StaffRole.admin,
    StaffRole.moderator,
    StaffRole.operations,
  ],
  'services.moderate': [
    StaffRole.superAdmin,
    StaffRole.admin,
    StaffRole.moderator,
  ],
  'bookings.read': [
    StaffRole.superAdmin,
    StaffRole.admin,
    StaffRole.support,
    StaffRole.operations,
  ],
  'bookings.resolve': [StaffRole.superAdmin, StaffRole.admin],
  'reviews.read': [StaffRole.superAdmin, StaffRole.admin, StaffRole.moderator],
  'reviews.moderate': [
    StaffRole.superAdmin,
    StaffRole.admin,
    StaffRole.moderator,
  ],
  'messages.read': [StaffRole.superAdmin, StaffRole.moderator],
  'notifications.read': [
    StaffRole.superAdmin,
    StaffRole.admin,
    StaffRole.operations,
  ],
  'notifications.send': [StaffRole.superAdmin, StaffRole.admin],
  'reports.read': [StaffRole.superAdmin, StaffRole.admin, StaffRole.moderator],
  'reports.resolve': [
    StaffRole.superAdmin,
    StaffRole.admin,
    StaffRole.moderator,
  ],
  'audit.read': [StaffRole.superAdmin, StaffRole.admin],
  'admins.read': [StaffRole.superAdmin, StaffRole.admin],
};

/// Permissions granted to [role] (client mirror of the backend matrix).
Set<String> permissionsFor(StaffRole role) => {
      for (final entry in kStaffPermissions.entries)
        if (entry.value.contains(role)) entry.key,
    };

/// Resolve the effective staff role, or null for ordinary participants.
///
/// Claims are authoritative when available (fail closed): if [claims] is
/// non-null (a token result was obtained), only the claims decide —
/// 1. claim `role` holding a staff role value, else
/// 2. legacy claim `admin == true` → [StaffRole.admin], else
/// 3. **null**, even if the document still shows a stale `staffRole`.
///    This is what makes revocation effective: demoted staff lose admin
///    routing as soon as their refreshed token no longer carries claims,
///    despite any stale document field.
///
/// Only when claims are unavailable (`claims == null`, e.g. offline model
/// parsing in tests/admin lists) do document fields decide, in order:
/// `staffRole`, then a staff/`admin` string in the document `role` field.
/// Participant docs (`seeker`/`provider`, no staff fields, no claims)
/// always resolve to null — never to a staff role.
StaffRole? resolveStaffRole({
  Map<String, dynamic>? claims,
  Object? staffRoleField,
  Object? documentRoleField,
}) {
  if (claims != null) {
    final fromClaims = StaffRole.fromValue(claims['role']);
    if (fromClaims != null) return fromClaims;
    if (claims['admin'] == true) return StaffRole.admin;
    return null;
  }
  final fromStaffField = StaffRole.fromValue(staffRoleField);
  if (fromStaffField != null) return fromStaffField;
  // Legacy doc-role values (exact 'admin' or a staff string). Participant
  // roles ('seeker'/'provider') and unknown values are NOT staff.
  return StaffRole.fromValue(documentRoleField);
}

/// Immutable staff context as confirmed by `GET /v1/admin/context`.
class StaffContext {
  const StaffContext({
    required this.uid,
    required this.role,
    required this.permissions,
    this.email,
  });

  final String uid;
  final StaffRole role;
  final Set<String> permissions;
  final String? email;

  bool can(String permission) => permissions.contains(permission);

  factory StaffContext.fromJson(Map<String, dynamic> json) {
    final role = StaffRole.fromValue(json['role']);
    if (role == null) {
      throw FormatException('Unknown staff role in admin context: ${json['role']}');
    }
    final rawPermissions = json['permissions'];
    return StaffContext(
      uid: json['uid']?.toString() ?? '',
      email: json['email']?.toString(),
      role: role,
      permissions: rawPermissions is List
          ? rawPermissions.map((p) => p.toString()).toSet()
          : permissionsFor(role),
    );
  }
}
