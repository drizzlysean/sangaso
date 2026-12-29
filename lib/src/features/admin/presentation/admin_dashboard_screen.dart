import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/constants/app_colors.dart';
import '../../../services/admin_api_service.dart';
import '../../../services/auth_service.dart';
import '../../../services/role_resolution.dart';

// ─── Admin Console ────────────────────────────────────────────────────────────
// Native Flutter administration on the trusted backend API
// (`/v1/admin/*`). Every read/write is permission-checked and audited
// server-side; this UI only hides controls the signed-in staff role cannot
// use. No direct-Firestore admin queries, no whole-collection downloads.

class _Section {
  const _Section(this.key, this.label, this.icon, this.permission);
  final String key;
  final String label;
  final IconData icon;
  final String permission;
}

const _sections = <_Section>[
  _Section('overview', 'Overview', Icons.dashboard_outlined, 'overview.read'),
  _Section('users', 'Users', Icons.people_outline, 'users.read'),
  _Section('providers', 'Providers', Icons.handyman_outlined, 'users.read'),
  _Section('verification', 'Verification', Icons.verified_outlined, 'users.read'),
  _Section('services', 'Services', Icons.list_alt_outlined, 'services.read'),
  _Section('bookings', 'Bookings', Icons.receipt_long_outlined, 'bookings.read'),
  _Section('reviews', 'Reviews', Icons.star_outline, 'reviews.read'),
  _Section('reports', 'Reports & Disputes', Icons.flag_outlined, 'reports.read'),
  _Section('staff', 'Staff & Admins', Icons.admin_panel_settings_outlined, 'admins.read'),
  _Section('notifications', 'Notifications', Icons.notifications_outlined, 'notifications.read'),
  _Section('audit', 'Audit Logs', Icons.fact_check_outlined, 'audit.read'),
];

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key, this.apiOverride});

  /// Test seam: inject a fake API client. Production uses the real one.
  final AdminApiService? apiOverride;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  late final AdminApiService _api = widget.apiOverride ?? AdminApiService();
  String _section = 'overview';
  StaffContext? _ctx;
  bool _ctxLoading = true;
  String? _ctxError;

  @override
  void initState() {
    super.initState();
    _loadContext();
  }

  Future<void> _loadContext() async {
    final auth = context.read<AuthService>();
    // Fast path: claims-derived/backend-confirmed context cached by auth.
    var ctx = auth.staffContext;
    if (ctx == null && auth.currentUserModel?.isStaff == true) {
      final role = auth.currentUserModel!.effectiveStaffRole;
      if (role != null) {
        ctx = StaffContext(
          uid: auth.currentUserModel!.id,
          role: role,
          permissions: permissionsFor(role),
        );
      }
    }
    if (mounted) setState(() => _ctx = ctx);
    try {
      final fresh = await _api.fetchContext();
      if (mounted) setState(() { _ctx = fresh; _ctxLoading = false; _ctxError = null; });
    } catch (e) {
      if (mounted) {
        setState(() {
          _ctxLoading = false;
          // Keep cached context if we have one; backend still enforces.
          _ctxError = _ctx == null ? 'Could not confirm your staff permissions: $e' : null;
        });
      }
    }
  }

  bool _can(String permission) => _ctx?.permissions.contains(permission) ?? false;

  List<_Section> get _visible {
    final ctx = _ctx;
    if (ctx == null) return const [];
    return _sections.where((s) {
      if (s.permission == 'admins.read') {
        return ctx.can('admins.read') || ctx.can('users.roles');
      }
      return ctx.can(s.permission);
    }).toList();
  }

  Widget _bodyFor(String key) {
    switch (key) {
      case 'users':
        return _UsersTab(api: _api, can: _can, mode: _UsersMode.all);
      case 'providers':
        return _UsersTab(api: _api, can: _can, mode: _UsersMode.providers);
      case 'verification':
        return _VerificationTab(api: _api, can: _can);
      case 'services':
        return _ServicesTab(api: _api, can: _can);
      case 'bookings':
        return _BookingsTab(api: _api, can: _can);
      case 'reviews':
        return _ReviewsTab(api: _api, can: _can);
      case 'reports':
        return _ReportsTab(api: _api, can: _can);
      case 'staff':
        return _StaffTab(api: _api, can: _can);
      case 'notifications':
        return _NotificationsTab(api: _api, can: _can);
      case 'audit':
        return _AuditTab(api: _api);
      default:
        return _OverviewTab(api: _api);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final active = visible.any((s) => s.key == _section) ? _section : (visible.isNotEmpty ? visible.first.key : 'overview');
    final activeSection = _sections.firstWhere((s) => s.key == active);

    return Scaffold(
      backgroundColor: AppColors.surfaceGrey,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        title: Row(children: [
          Container(
            width: 32, height: 32,
            decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(8)),
            child: const Icon(Icons.admin_panel_settings_outlined, size: 18, color: Colors.white),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(activeSection.label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.text1), overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_outlined, size: 20),
            tooltip: 'Refresh',
            onPressed: () => setState(() { _section = active; }),
          ),
          IconButton(icon: const Icon(Icons.logout_outlined, size: 20), tooltip: 'Log out', onPressed: _logout),
        ],
      ),
      drawer: Drawer(
        child: SafeArea(
          child: Column(children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Admin Console', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.text1)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _ctx == null ? 'Staff' : 'Signed in as ${_ctx!.role.value}',
                  style: const TextStyle(fontSize: 12, color: AppColors.text3),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _ctxLoading && _ctx == null
                  ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                  : ListView(
                      children: visible.map((s) => ListTile(
                        leading: Icon(s.icon, color: s.key == active ? AppColors.primary : AppColors.text2),
                        title: Text(s.label, style: TextStyle(
                          fontWeight: s.key == active ? FontWeight.w600 : FontWeight.w400,
                          color: s.key == active ? AppColors.primary : AppColors.text1,
                        )),
                        selected: s.key == active,
                        selectedTileColor: AppColors.primaryDim,
                        onTap: () {
                          setState(() => _section = s.key);
                          Navigator.pop(context);
                        },
                      )).toList(),
                    ),
            ),
          ]),
        ),
      ),
      body: _ctxLoading && _ctx == null
          ? const _LoadingState()
          : _ctxError != null
              ? _ErrorState(message: _ctxError!, onRetry: _loadContext)
              : _ctx == null
                  ? const _AccessDeniedState()
                  : KeyedSubtree(key: ValueKey(active), child: _bodyFor(active)),
    );
  }

  void _logout() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: const Text('Log out?', style: TextStyle(fontSize: 15)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        ElevatedButton(onPressed: () => Navigator.pop(context, true), style: ElevatedButton.styleFrom(backgroundColor: AppColors.error), child: const Text('Log out')),
      ],
    ));
    if (ok == true && mounted) {
      await context.read<AuthService>().signOut();
      if (mounted) context.go('/login');
    }
  }
}

// ─── Shared helpers ───────────────────────────────────────────────────────────

String _str(Map<String, dynamic> m, String key, [String fallback = '']) {
  final v = m[key];
  if (v == null) return fallback;
  final s = v.toString();
  return s.isEmpty ? fallback : s;
}

String _dateStr(Object? v) {
  if (v == null) return '';
  final s = v.toString();
  return s.length >= 10 ? s.substring(0, 10) : s;
}

Map<String, dynamic> _asMap(Object? v) =>
    v is Map ? v.map((k, val) => MapEntry(k.toString(), val)) : {};

void _snack(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(message),
    backgroundColor: error ? AppColors.error : null,
  ));
}

/// Confirmation dialog. Returns true only when confirmed.
Future<bool> _confirm(BuildContext context, String title, String message) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        ElevatedButton(onPressed: () => Navigator.pop(context, true), style: ElevatedButton.styleFrom(backgroundColor: AppColors.error), child: const Text('Confirm')),
      ],
    ),
  );
  return ok == true;
}

/// Reason entry dialog. Returns the trimmed reason, or null when cancelled.
/// When [required] is true (min 3 chars per backend schemas) Confirm stays
/// disabled until valid.
Future<String?> _reasonDialog(
  BuildContext context, {
  required String title,
  required String message,
  required bool required,
  String hint = 'Reason (recorded in the audit log)',
}) async {
  final ctrl = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(message),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(hintText: hint, border: const OutlineInputBorder()),
            onChanged: (_) => setLocal(() {}),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: (!required || ctrl.text.trim().length >= 3) ? () => Navigator.pop(ctx, ctrl.text.trim()) : null,
            child: const Text('Confirm'),
          ),
        ],
      ),
    ),
  );
  ctrl.dispose();
  return result;
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();
  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(16),
        children: List.generate(5, (_) => Container(
          height: 72,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.border)),
          child: const Center(child: SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))),
        )),
      );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline, size: 40, color: AppColors.error),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: AppColors.text2)),
            const SizedBox(height: 16),
            ElevatedButton(onPressed: onRetry, child: const Text('Retry')),
          ]),
        ),
      );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState(this.message);
  final String message;
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: AppColors.text3))));
}

class _AccessDeniedState extends StatelessWidget {
  const _AccessDeniedState();
  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('This account does not have staff access. If you believe this is wrong, contact Sangaso support.', textAlign: TextAlign.center),
        ),
      );
}

Widget _chip(String label, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: color)),
    );

Widget _card({required Widget child, EdgeInsets? padding}) => Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: padding ?? const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.border)),
      child: child,
    );

// ─── Overview ─────────────────────────────────────────────────────────────────

class _OverviewTab extends StatefulWidget {
  const _OverviewTab({required this.api});
  final AdminApiService api;
  @override
  State<_OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends State<_OverviewTab> {
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _error = null; });
    try {
      final data = await widget.api.fetchOverview();
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return _ErrorState(message: _error!, onRetry: _load);
    final data = _data;
    if (data == null) return const _LoadingState();
    final users = _asMap(data['users']);
    final services = _asMap(data['services']);
    final bookings = _asMap(data['bookings']);
    final byStatus = _asMap(bookings['byStatus']);
    final reviews = _asMap(data['reviews']);
    final recent = (data['recentBookings'] as List?)?.whereType<Map>().toList() ?? const [];

    Widget stat(String label, Object? value, IconData icon) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.border)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, size: 20, color: AppColors.primary),
              const SizedBox(height: 8),
              Text('$value', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.text1)),
              Text(label, style: const TextStyle(fontSize: 11, color: AppColors.text3)),
            ]),
          ),
        );

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(children: [
            stat('Total users', users['total'] ?? 0, Icons.people_outline),
            const SizedBox(width: 10),
            stat('Providers', users['providers'] ?? 0, Icons.handyman_outlined),
            const SizedBox(width: 10),
            stat('Seekers', users['seekers'] ?? 0, Icons.person_outline),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            stat('Verified providers', users['verifiedProviders'] ?? 0, Icons.verified_outlined),
            const SizedBox(width: 10),
            stat('Pending verification', users['unverifiedProviders'] ?? 0, Icons.pending_actions_outlined),
            const SizedBox(width: 10),
            stat('Open reports', _asMap(data['reports'])['open'] ?? 0, Icons.flag_outlined),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            stat('Active services', services['active'] ?? 0, Icons.list_alt_outlined),
            const SizedBox(width: 10),
            stat('Total bookings', bookings['total'] ?? 0, Icons.receipt_long_outlined),
            const SizedBox(width: 10),
            stat('Reviews', reviews['total'] ?? 0, Icons.star_outline),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            stat('Banned', users['banned'] ?? 0, Icons.block_outlined),
            const SizedBox(width: 10),
            stat('Suspended', users['suspended'] ?? 0, Icons.pause_circle_outline),
            const SizedBox(width: 10),
            stat('Avg rating', reviews['averageRating'] ?? '—', Icons.star_rate_outlined),
          ]),
          const SizedBox(height: 20),
          const Text('Bookings by status', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text1)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: byStatus.entries.map((e) => _chip('${e.key}: ${e.value}', AppColors.info)).toList()),
          const SizedBox(height: 20),
          const Text('Recent bookings', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text1)),
          const SizedBox(height: 8),
          if (recent.isEmpty) const _EmptyState('No bookings yet.'),
          ...recent.map((raw) {
            final b = raw.map((k, v) => MapEntry(k.toString(), v));
            return _card(child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_str(b, 'serviceType', 'Booking'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
                Text('${_str(b, 'seekerName')} → ${_str(b, 'providerName')} · ${_dateStr(b['createdAt'])}', style: const TextStyle(fontSize: 11, color: AppColors.text3)),
              ])),
              _chip(_str(b, 'status', '—'), AppColors.warning),
            ]));
          }),
          const SizedBox(height: 8),
          Text('Live counts${data['generatedAt'] != null ? ' · generated ${_dateStr(data['generatedAt'])}' : ''}. Average rating is computed by the backend over its review sample.', style: const TextStyle(fontSize: 11, color: AppColors.text3)),
        ],
      ),
    );
  }
}

// ─── Users / Providers ────────────────────────────────────────────────────────

enum _UsersMode { all, providers }

class _UsersTab extends StatefulWidget {
  const _UsersTab({required this.api, required this.can, required this.mode});
  final AdminApiService api;
  final bool Function(String) can;
  final _UsersMode mode;
  @override
  State<_UsersTab> createState() => _UsersTabState();
}

class _UsersTabState extends State<_UsersTab> {
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _error;
  String _search = '';

  @override
  void initState() { super.initState(); _load(); }

  @override
  void dispose() { _debounce?.cancel(); _searchCtrl.dispose(); super.dispose(); }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      var rows = await widget.api.searchUsers(_search, limit: 200);
      if (widget.mode == _UsersMode.providers) {
        rows = rows.where((r) => r['role'] == 'provider').toList();
      }
      if (mounted) setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _search = v.trim();
      _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: TextField(
          controller: _searchCtrl,
          onChanged: _onSearch,
          decoration: const InputDecoration(
            hintText: 'Search name, email, phone…',
            prefixIcon: Icon(Icons.search, size: 16),
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(),
          ),
        ),
      ),
      Expanded(child: _buildList()),
    ]);
  }

  Widget _buildList() {
    if (_loading) return const _LoadingState();
    if (_error != null) return _ErrorState(message: _error!, onRetry: _load);
    if (_rows.isEmpty) return const _EmptyState('No users found.');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: _rows.length,
        separatorBuilder: (_, __) => const SizedBox(height: 2),
        itemBuilder: (context, i) => _UserCard(api: widget.api, can: widget.can, user: _rows[i], onChanged: _load),
      ),
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard({required this.api, required this.can, required this.user, required this.onChanged});
  final AdminApiService api;
  final bool Function(String) can;
  final Map<String, dynamic> user;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final name = _str(user, 'displayName', _str(user, 'email', 'Unknown'));
    final banned = user['isBanned'] == true;
    final suspended = user['isSuspended'] == true;
    final staffRole = _str(user, 'staffRole');
    return InkWell(
      onTap: () => _openDetail(context),
      child: _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: AppColors.primaryDim,
            backgroundImage: _str(user, 'photoUrl').isNotEmpty ? NetworkImage(_str(user, 'photoUrl')) : null,
            child: _str(user, 'photoUrl').isEmpty ? Text(name[0].toUpperCase(), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)) : null,
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1), overflow: TextOverflow.ellipsis),
            Text(_str(user, 'email', '—'), style: const TextStyle(fontSize: 11, color: AppColors.text3), overflow: TextOverflow.ellipsis),
          ])),
          if (banned) _chip('Banned', AppColors.error),
          if (suspended) ...[const SizedBox(width: 6), _chip('Suspended', AppColors.warning)],
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          _chip(_str(user, 'role', 'seeker'), AppColors.primary),
          if (staffRole.isNotEmpty) _chip(staffRole, AppColors.info),
          if (user['kycApproved'] == true) _chip('KYC approved', AppColors.success),
          if (user['role'] == 'provider' && user['kycApproved'] != true) _chip('KYC pending', AppColors.warning),
          if (_dateStr(user['createdAt']).isNotEmpty) _chip('Joined ${_dateStr(user['createdAt'])}', AppColors.text3),
        ]),
      ])),
    );
  }

  Future<void> _openDetail(BuildContext context) async {
    final uid = _str(user, 'id');
    if (uid.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (_) => _UserDetailSheet(api: api, can: can, uid: uid, initial: user, onChanged: onChanged),
    );
  }
}

class _UserDetailSheet extends StatefulWidget {
  const _UserDetailSheet({required this.api, required this.can, required this.uid, required this.initial, required this.onChanged});
  final AdminApiService api;
  final bool Function(String) can;
  final String uid;
  final Map<String, dynamic> initial;
  final VoidCallback onChanged;

  @override
  State<_UserDetailSheet> createState() => _UserDetailSheetState();
}

class _UserDetailSheetState extends State<_UserDetailSheet> {
  Map<String, dynamic>? _detail;
  String? _error;
  bool _busy = false;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final d = await widget.api.fetchUserDetail(widget.uid);
      if (mounted) setState(() { _detail = d; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Map<String, dynamic> get _user => _asMap(_detail?['user']).isNotEmpty ? _asMap(_detail?['user']) : widget.initial;

  Future<void> _action(String label, Future<void> Function() run) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await run();
      if (mounted) _snack(context, label);
      widget.onChanged();
      await _load();
    } catch (e) {
      if (mounted) _snack(context, 'Action failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _btn(String label, VoidCallback? onPressed, {Color? fg}) => OutlinedButton(
        onPressed: _busy ? null : onPressed,
        style: OutlinedButton.styleFrom(foregroundColor: fg ?? AppColors.text1, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 10)),
        child: Text(label, style: const TextStyle(fontSize: 12)),
      );

  @override
  Widget build(BuildContext context) {
    final user = _user;
    final auth = _asMap(_detail?['auth']);
    final counts = _asMap(_detail?['counts']);
    final banned = user['isBanned'] == true;
    final suspended = user['isSuspended'] == true;
    final isProvider = user['role'] == 'provider';
    final kycApproved = user['kycApproved'] == true;
    final canModerate = widget.can('users.moderate');
    final canRoles = widget.can('users.roles');

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.all(20),
        children: [
          Text(_str(user, 'displayName', _str(user, 'email', 'User')), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.text1)),
          const SizedBox(height: 4),
          Text(_str(user, 'email', '—'), style: const TextStyle(fontSize: 12, color: AppColors.text3)),
          const SizedBox(height: 12),
          if (_error != null) ...[
            Text('Could not load full details: $_error', style: const TextStyle(fontSize: 12, color: AppColors.error)),
            const SizedBox(height: 8),
          ],
          Wrap(spacing: 6, runSpacing: 6, children: [
            _chip('Role: ${_str(user, 'role', 'seeker')}', AppColors.primary),
            if (_str(user, 'staffRole').isNotEmpty) _chip('Staff: ${_str(user, 'staffRole')}', AppColors.info),
            if (banned) _chip('Banned', AppColors.error),
            if (suspended) _chip('Suspended', AppColors.warning),
            _chip('Email verified: ${auth['emailVerified'] == true || user['isVerified'] == true ? 'check' : 'not'}', AppColors.text2),
            _chip('KYC: ${kycApproved ? 'approved' : 'not approved'}', kycApproved ? AppColors.success : AppColors.warning),
          ]),
          const SizedBox(height: 12),
          _infoRow('Phone', _str(user, 'phoneNumber', '—')),
          _infoRow('City', _str(user, 'city', '—')),
          _infoRow('Trading name', _str(user, 'tradingName', '—')),
          _infoRow('Category', _str(user, 'category', '—')),
          _infoRow('Joined', _dateStr(user['createdAt'])),
          if (counts.isNotEmpty)
            _infoRow('Activity', '${counts['services'] ?? 0} services · ${counts['bookingsAsSeeker'] ?? 0} as seeker · ${counts['bookingsAsProvider'] ?? 0} as provider · ${counts['reportsAgainst'] ?? 0} reports against'),
          const SizedBox(height: 16),
          if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
          if (canModerate) ...[
            const Text('Moderation', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.text1)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _btn(banned ? 'Reinstate (unban)' : 'Ban account', () async {
                if (!banned) {
                  final reason = await _reasonDialog(context, title: 'Ban account?', message: 'This prevents ${_str(user, 'displayName', _str(user, 'email'))} from using protected marketplace operations. A reason is required and recorded.', required: true);
                  if (reason == null || !mounted) return;
                  await _action('Account banned', () => widget.api.moderateUser(widget.uid, isBanned: true, reason: reason));
                } else {
                  if (await _confirm(context, 'Reinstate account?', 'Remove the ban from this account?')) {
                    await _action('Ban removed', () => widget.api.moderateUser(widget.uid, isBanned: false));
                  }
                }
              }, fg: AppColors.error),
              _btn(suspended ? 'Reinstate (unsuspend)' : 'Suspend account', () async {
                if (!suspended) {
                  final reason = await _reasonDialog(context, title: 'Suspend account?', message: 'Temporary suspension blocks protected operations until reinstated. A reason is required and recorded.', required: true);
                  if (reason == null || !mounted) return;
                  await _action('Account suspended', () => widget.api.moderateUser(widget.uid, isSuspended: true, reason: reason));
                } else {
                  if (await _confirm(context, 'Reinstate account?', 'Remove the suspension from this account?')) {
                    await _action('Suspension removed', () => widget.api.moderateUser(widget.uid, isSuspended: false));
                  }
                }
              }, fg: AppColors.warning),
              if (isProvider && !kycApproved)
                _btn('Approve KYC', () async {
                  if (await _confirm(context, 'Approve provider?', 'Approve ${_str(user, 'displayName', _str(user, 'email'))} as a verified provider?')) {
                    await _action('Provider approved', () => widget.api.moderateUser(widget.uid, kycApproved: true));
                  }
                }, fg: AppColors.success),
              if (isProvider && kycApproved)
                _btn('Revoke KYC approval', () async {
                  final reason = await _reasonDialog(context, title: 'Revoke approval?', message: 'This removes provider verification. A reason is required and recorded.', required: true);
                  if (reason == null || !mounted) return;
                  await _action('KYC approval revoked', () => widget.api.moderateUser(widget.uid, kycApproved: false, reason: reason));
                }, fg: AppColors.error),
              if (isProvider)
                _btn('Reject KYC', () async {
                  final reason = await _reasonDialog(context, title: 'Reject KYC?', message: 'Reject this provider verification application. A reason is required, recorded, and no longer discarded.', required: true);
                  if (reason == null || !mounted) return;
                  await _action('KYC rejected', () => widget.api.moderateUser(widget.uid, kycApproved: false, reason: reason));
                }, fg: AppColors.error),
            ]),
            const SizedBox(height: 16),
          ],
          if (canRoles) ...[
            const Text('Staff role (Super Admin only)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.text1)),
            const SizedBox(height: 8),
            _btn('Change staff role…', () async {
              final picked = await showModalBottomSheet<String>(
                context: context,
                builder: (_) => const _RolePickerSheet(),
              );
              if (picked == null || !mounted) return;
              final reason = await _reasonDialog(context, title: 'Change staff role?', message: 'Assign role "$picked". This is recorded in the audit log and the user must sign in again to pick up new claims.', required: false);
              if (reason == null || !mounted) return;
              await _action('Role updated', () => widget.api.setUserRole(widget.uid, picked, reason: reason.isEmpty ? null : reason));
            }),
            const SizedBox(height: 8),
            const Text('Removing staff access (role = none) preserves the participant account.', style: TextStyle(fontSize: 11, color: AppColors.text3)),
          ],
          const SizedBox(height: 24),
          Text('UID: ${widget.uid}', style: const TextStyle(fontSize: 10, color: AppColors.text3)),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 110, child: Text(label, style: const TextStyle(fontSize: 12, color: AppColors.text3))),
          Expanded(child: Text(value, style: const TextStyle(fontSize: 12, color: AppColors.text1))),
        ]),
      );
}

class _RolePickerSheet extends StatelessWidget {
  const _RolePickerSheet();
  static const _options = <(String, String)>[
    ('super_admin', 'Super Admin'),
    ('admin', 'Admin'),
    ('moderator', 'Moderator (moderation officer)'),
    ('support', 'Support (support officer)'),
    ('operations', 'Operations (operations officer)'),
    ('none', 'Remove staff access'),
  ];
  @override
  Widget build(BuildContext context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.all(16), child: Text('Select staff role', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
          ..._options.map((o) => ListTile(
                title: Text(o.$2),
                subtitle: Text(o.$1),
                onTap: () => Navigator.pop(context, o.$1),
              )),
          const SizedBox(height: 8),
        ]),
      );
}

// ─── Verification queue ───────────────────────────────────────────────────────

class _VerificationTab extends StatefulWidget {
  const _VerificationTab({required this.api, required this.can});
  final AdminApiService api;
  final bool Function(String) can;
  @override
  State<_VerificationTab> createState() => _VerificationTabState();
}

class _VerificationTabState extends State<_VerificationTab> {
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final all = await widget.api.searchUsers('', limit: 500);
      final pending = all.where((r) => r['role'] == 'provider' && r['kycApproved'] != true).toList();
      if (mounted) setState(() { _rows = pending; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const _LoadingState();
    if (_error != null) return _ErrorState(message: _error!, onRetry: _load);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Providers awaiting verification (kycApproved = false). Approval is provider approval only — it never changes email verification.', style: TextStyle(fontSize: 12, color: AppColors.text3)),
          const SizedBox(height: 12),
          if (_rows.isEmpty) const _EmptyState('No providers pending verification.'),
          ..._rows.map((u) => _UserCard(api: widget.api, can: widget.can, user: u, onChanged: _load)),
        ],
      ),
    );
  }
}

// ─── Services ─────────────────────────────────────────────────────────────────

class _ServicesTab extends StatefulWidget {
  const _ServicesTab({required this.api, required this.can});
  final AdminApiService api;
  final bool Function(String) can;
  @override
  State<_ServicesTab> createState() => _ServicesTabState();
}

class _ServicesTabState extends State<_ServicesTab> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _error;
  String _query = '';
  String _active = 'all';

  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _debounce?.cancel(); _ctrl.dispose(); super.dispose(); }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final rows = await widget.api.fetchServices(
        query: _query,
        active: _active == 'all' ? null : _active == 'active',
        limit: 200,
      );
      if (mounted) setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canModerate = widget.can('services.moderate');
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Row(children: [
          Expanded(child: TextField(
            controller: _ctrl,
            onChanged: (v) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 400), () { _query = v.trim(); _load(); });
            },
            decoration: const InputDecoration(hintText: 'Search services…', prefixIcon: Icon(Icons.search, size: 16), isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
          )),
          const SizedBox(width: 10),
          DropdownButton<String>(
            value: _active,
            items: const [
              DropdownMenuItem(value: 'all', child: Text('All')),
              DropdownMenuItem(value: 'active', child: Text('Active')),
              DropdownMenuItem(value: 'inactive', child: Text('Hidden')),
            ],
            onChanged: (v) { setState(() => _active = v ?? 'all'); _load(); },
          ),
        ]),
      ),
      Expanded(child: _buildList(canModerate)),
    ]);
  }

  Widget _buildList(bool canModerate) {
    if (_loading) return const _LoadingState();
    if (_error != null) return _ErrorState(message: _error!, onRetry: _load);
    if (_rows.isEmpty) return const _EmptyState('No services found.');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: _rows.length,
        itemBuilder: (context, i) {
          final s = _rows[i];
          final active = s['isActive'] == true;
          final images = (s['imageUrls'] as List?) ?? const [];
          return _card(child: Row(children: [
            if (images.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network('${images.first}', width: 52, height: 52, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox(width: 52, height: 52, child: Icon(Icons.image_not_supported_outlined, color: AppColors.text3))),
              )
            else
              Container(width: 52, height: 52, decoration: BoxDecoration(color: AppColors.surfaceGrey, borderRadius: BorderRadius.circular(8)), child: const Icon(Icons.handyman_outlined, color: AppColors.text3)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_str(s, 'name', 'Service'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1), overflow: TextOverflow.ellipsis),
              Text(_str(s, 'description', _str(s, 'category', '—')), style: const TextStyle(fontSize: 11, color: AppColors.text3), maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Wrap(spacing: 6, children: [
                _chip(active ? 'Active' : 'Hidden', active ? AppColors.success : AppColors.warning),
                if (_str(s, 'category').isNotEmpty) _chip(_str(s, 'category'), AppColors.info),
                _chip('K${(s['price'] as num?)?.toStringAsFixed(0) ?? '0'}', AppColors.text2),
              ]),
            ])),
            if (canModerate)
              TextButton(
                onPressed: () async {
                  final id = _str(s, 'id');
                  final ok = await _confirm(context, active ? 'Hide service?' : 'Restore service?', active ? 'This listing will no longer be shown to seekers.' : 'This listing becomes visible again.');
                  if (!ok || !mounted) return;
                  try {
                    await widget.api.setServiceActive(id, !active);
                    _snack(context, active ? 'Service hidden' : 'Service restored');
                    _load();
                  } catch (e) {
                    if (mounted) _snack(context, 'Action failed: $e', error: true);
                  }
                },
                child: Text(active ? 'Hide' : 'Restore', style: TextStyle(fontSize: 12, color: active ? AppColors.error : AppColors.success)),
              ),
          ]));
        },
      ),
    );
  }
}

// ─── Bookings ─────────────────────────────────────────────────────────────────

class _BookingsTab extends StatefulWidget {
  const _BookingsTab({required this.api, required this.can});
  final AdminApiService api;
  final bool Function(String) can;
  @override
  State<_BookingsTab> createState() => _BookingsTabState();
}

class _BookingsTabState extends State<_BookingsTab> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _error;
  String _query = '';
  String _status = 'all';

  static const _statuses = ['all', 'requested', 'accepted', 'inProgress', 'completed', 'cancelled', 'declined'];

  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _debounce?.cancel(); _ctrl.dispose(); super.dispose(); }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final rows = await widget.api.fetchBookings(status: _status == 'all' ? null : _status, query: _query, limit: 200);
      if (mounted) setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  Color _statusColor(String s) => switch (s) {
        'completed' => AppColors.success,
        'accepted' => AppColors.info,
        'inProgress' => AppColors.primary,
        'declined' || 'cancelled' => AppColors.error,
        _ => AppColors.warning,
      };

  @override
  Widget build(BuildContext context) {
    final canResolve = widget.can('bookings.resolve');
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: TextField(
          controller: _ctrl,
          onChanged: (v) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 400), () { _query = v.trim(); _load(); });
          },
          decoration: const InputDecoration(hintText: 'Search bookings…', prefixIcon: Icon(Icons.search, size: 16), isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
        ),
      ),
      SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          children: _statuses.map((s) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(s == 'all' ? 'All' : s),
                  selected: _status == s,
                  onSelected: (_) { setState(() => _status = s); _load(); },
                ),
              )).toList(),
        ),
      ),
      Expanded(child: _buildList(canResolve)),
    ]);
  }

  Widget _buildList(bool canResolve) {
    if (_loading) return const _LoadingState();
    if (_error != null) return _ErrorState(message: _error!, onRetry: _load);
    if (_rows.isEmpty) return const _EmptyState('No bookings found.');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: _rows.length,
        itemBuilder: (context, i) {
          final b = _rows[i];
          final status = _str(b, 'status', 'requested');
          final cancellable = ['requested', 'accepted', 'inProgress'].contains(status);
          return _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_str(b, 'serviceType', _str(b, 'serviceName', 'Booking')), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
                Text('${_str(b, 'seekerName', 'Seeker')} → ${_str(b, 'providerName', 'Provider')}', style: const TextStyle(fontSize: 11, color: AppColors.text3)),
                Text('${_dateStr(b['scheduledTime'])} · ${_str(b, 'address', '—')}', style: const TextStyle(fontSize: 11, color: AppColors.text3), maxLines: 1, overflow: TextOverflow.ellipsis),
              ])),
              Column(children: [
                _chip(status, _statusColor(status)),
                const SizedBox(height: 4),
                Text('K${(b['price'] as num?)?.toStringAsFixed(0) ?? '0'}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary)),
              ]),
            ]),
            if (canResolve && cancellable) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () async {
                  final reason = await _reasonDialog(context, title: 'Cancel booking?', message: 'Admin cancellation notifies both parties and is recorded. Ownership and payment history are never rewritten.', required: true);
                  if (reason == null || !mounted) return;
                  try {
                    await widget.api.cancelBooking(_str(b, 'id'), reason);
                    _snack(context, 'Booking cancelled');
                    _load();
                  } catch (e) {
                    if (mounted) _snack(context, 'Action failed: $e', error: true);
                  }
                },
                style: OutlinedButton.styleFrom(foregroundColor: AppColors.error, side: const BorderSide(color: AppColors.error), minimumSize: const Size(0, 34)),
                child: const Text('Cancel booking', style: TextStyle(fontSize: 12)),
              ),
            ],
          ]));
        },
      ),
    );
  }
}

// ─── Reviews ──────────────────────────────────────────────────────────────────

class _ReviewsTab extends StatefulWidget {
  const _ReviewsTab({required this.api, required this.can});
  final AdminApiService api;
  final bool Function(String) can;
  @override
  State<_ReviewsTab> createState() => _ReviewsTabState();
}

class _ReviewsTabState extends State<_ReviewsTab> {
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final rows = await widget.api.fetchReviews(limit: 200);
      if (mounted) setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canModerate = widget.can('reviews.moderate');
    if (_loading) return const _LoadingState();
    if (_error != null) return _ErrorState(message: _error!, onRetry: _load);
    if (_rows.isEmpty) return const _EmptyState('No reviews found.');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _rows.length,
        itemBuilder: (context, i) {
          final r = _rows[i];
          final hidden = r['isHidden'] == true || r['moderationStatus'] == 'hidden';
          return _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(_str(r, 'seekerName', 'Review'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1))),
              _chip('${r['rating'] ?? '—'} ★', AppColors.warning),
              if (hidden) ...[const SizedBox(width: 6), _chip('Hidden', AppColors.error)],
            ]),
            if (_str(r, 'comment').isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(_str(r, 'comment'), style: const TextStyle(fontSize: 12, color: AppColors.text2)),
            ],
            if (canModerate) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () async {
                  final reason = await _reasonDialog(context, title: hidden ? 'Restore review?' : 'Hide review?', message: hidden ? 'This review becomes visible again.' : 'This review is hidden from public display. A reason is required and recorded.', required: true);
                  if (reason == null || !mounted) return;
                  try {
                    await widget.api.moderateReview(_str(r, 'id'), hidden: !hidden, reason: reason);
                    _snack(context, hidden ? 'Review restored' : 'Review hidden');
                    _load();
                  } catch (e) {
                    if (mounted) _snack(context, 'Action failed: $e', error: true);
                  }
                },
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 34)),
                child: Text(hidden ? 'Restore' : 'Hide review', style: const TextStyle(fontSize: 12)),
              ),
            ],
          ]));
        },
      ),
    );
  }
}

// ─── Reports ──────────────────────────────────────────────────────────────────

class _ReportsTab extends StatefulWidget {
  const _ReportsTab({required this.api, required this.can});
  final AdminApiService api;
  final bool Function(String) can;
  @override
  State<_ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends State<_ReportsTab> {
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _error;
  String _status = 'open';

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final rows = await widget.api.fetchReports(_status, limit: 200);
      if (mounted) setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canResolve = widget.can('reports.resolve');
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Row(children: [
          const Text('Status:', style: TextStyle(fontSize: 13, color: AppColors.text3)),
          const SizedBox(width: 10),
          DropdownButton<String>(
            value: _status,
            items: const [
              DropdownMenuItem(value: 'open', child: Text('Open')),
              DropdownMenuItem(value: 'resolved', child: Text('Resolved')),
              DropdownMenuItem(value: 'dismissed', child: Text('Dismissed')),
              DropdownMenuItem(value: 'escalated', child: Text('Escalated')),
            ],
            onChanged: (v) { setState(() => _status = v ?? 'open'); _load(); },
          ),
        ]),
      ),
      Expanded(child: _buildList(canResolve)),
    ]);
  }

  Widget _buildList(bool canResolve) {
    if (_loading) return const _LoadingState();
    if (_error != null) return _ErrorState(message: _error!, onRetry: _load);
    if (_rows.isEmpty) return _EmptyState('No $_status reports.');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: _rows.length,
        itemBuilder: (context, i) {
          final r = _rows[i];
          return _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('${_str(r, 'targetType', 'report')} · ${_str(r, 'reason', '—')}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1))),
              _chip(_str(r, 'status', _status), AppColors.warning),
            ]),
            if (_str(r, 'details').isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(_str(r, 'details'), style: const TextStyle(fontSize: 12, color: AppColors.text2)),
            ],
            const SizedBox(height: 6),
            Text('Target: ${_str(r, 'targetId', '—')} · ${_dateStr(r['createdAt'])}', style: const TextStyle(fontSize: 11, color: AppColors.text3)),
            if (_str(r, 'resolutionNote').isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Resolution: ${_str(r, 'resolutionNote')}', style: const TextStyle(fontSize: 11, color: AppColors.text2)),
            ],
            if (canResolve && _status == 'open') ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: ['resolved', 'dismissed', 'escalated'].map((decision) => OutlinedButton(
                    onPressed: () async {
                      final note = await _reasonDialog(context, title: 'Mark ${decision}?', message: 'A resolution note (min 3 characters) is required and recorded.', required: true);
                      if (note == null || !mounted) return;
                      try {
                        await widget.api.resolveReport(_str(r, 'id'), decision, note);
                        _snack(context, 'Report $decision');
                        _load();
                      } catch (e) {
                        if (mounted) _snack(context, 'Action failed: $e', error: true);
                      }
                    },
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 34)),
                    child: Text(decision, style: const TextStyle(fontSize: 12)),
                  )).toList()),
            ],
          ]));
        },
      ),
    );
  }
}

// ─── Staff & Admins ───────────────────────────────────────────────────────────

class _StaffTab extends StatefulWidget {
  const _StaffTab({required this.api, required this.can});
  final AdminApiService api;
  final bool Function(String) can;
  @override
  State<_StaffTab> createState() => _StaffTabState();
}

class _StaffTabState extends State<_StaffTab> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _admins = const [];
  List<Map<String, dynamic>> _found = const [];
  bool _loading = true;
  bool _searching = false;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _debounce?.cancel(); _ctrl.dispose(); super.dispose(); }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final rows = await widget.api.fetchAdmins();
      if (mounted) setState(() { _admins = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  Future<void> _search(String v) async {
    if (v.trim().isEmpty) { setState(() => _found = const []); return; }
    setState(() => _searching = true);
    try {
      final rows = await widget.api.searchUsers(v.trim(), limit: 50);
      if (mounted) setState(() { _found = rows; _searching = false; });
    } catch (e) {
      if (mounted) { setState(() => _searching = false); _snack(context, 'Search failed: $e', error: true); }
    }
  }

  Future<void> _assignRole(Map<String, dynamic> user) async {
    final picked = await showModalBottomSheet<String>(context: context, builder: (_) => const _RolePickerSheet());
    if (picked == null || !mounted) return;
    final reason = await _reasonDialog(context, title: 'Change staff role?', message: 'Assign "$picked" to ${_str(user, 'displayName', _str(user, 'email'))}? Recorded in the audit log; the user must sign in again for new claims. The last Super Admin cannot be removed.', required: false);
    if (reason == null || !mounted) return;
    try {
      await widget.api.setUserRole(_str(user, 'id'), picked, reason: reason.isEmpty ? null : reason);
      _snack(context, 'Role updated');
      _load();
    } catch (e) {
      if (mounted) _snack(context, 'Action failed: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canRoles = widget.can('users.roles');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Current staff', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text1)),
          const SizedBox(height: 8),
          if (_loading) const _LoadingState(),
          if (_error != null) _ErrorState(message: _error!, onRetry: _load),
          if (!_loading && _admins.isEmpty) const _EmptyState('No staff accounts found.'),
          ..._admins.map((a) => _card(child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_str(a, 'displayName', _str(a, 'email', 'Staff')), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
                  Text(_str(a, 'email', '—'), style: const TextStyle(fontSize: 11, color: AppColors.text3)),
                ])),
                _chip(_str(a, 'staffRole', 'staff'), AppColors.info),
                if (canRoles) IconButton(icon: const Icon(Icons.edit_outlined, size: 18), tooltip: 'Change role', onPressed: () => _assignRole(a)),
              ]))),
          const SizedBox(height: 16),
          const Text('Promote an existing Sangaso user', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text1)),
          const SizedBox(height: 4),
          const Text('Search by name, email or phone. No new account is created.', style: TextStyle(fontSize: 11, color: AppColors.text3)),
          const SizedBox(height: 8),
          TextField(
            controller: _ctrl,
            onChanged: (v) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 400), () => _search(v));
            },
            decoration: const InputDecoration(hintText: 'Search existing users…', prefixIcon: Icon(Icons.search, size: 16), isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
          ),
          if (_searching) const Padding(padding: EdgeInsets.all(16), child: Center(child: SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2)))),
          ..._found.map((u) => _UserCard(api: widget.api, can: widget.can, user: u, onChanged: _load)),
          if (!canRoles) ...[
            const SizedBox(height: 8),
            const Text('Only a Super Admin can assign or revoke staff roles.', style: TextStyle(fontSize: 11, color: AppColors.text3)),
          ],
        ],
      ),
    );
  }
}

// ─── Notifications ────────────────────────────────────────────────────────────

class _NotificationsTab extends StatefulWidget {
  const _NotificationsTab({required this.api, required this.can});
  final AdminApiService api;
  final bool Function(String) can;
  @override
  State<_NotificationsTab> createState() => _NotificationsTabState();
}

class _NotificationsTabState extends State<_NotificationsTab> {
  final _titleCtrl = TextEditingController();
  final _bodyCtrl = TextEditingController();
  final _uidCtrl = TextEditingController();
  String _audience = 'all';
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _titleCtrl.dispose(); _bodyCtrl.dispose(); _uidCtrl.dispose(); super.dispose(); }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final rows = await widget.api.fetchNotifications();
      if (mounted) setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  Future<void> _send() async {
    final title = _titleCtrl.text.trim();
    final message = _bodyCtrl.text.trim();
    if (title.isEmpty || message.isEmpty) {
      _snack(context, 'Title and message are required.', error: true);
      return;
    }
    if (_audience == 'user' && _uidCtrl.text.trim().isEmpty) {
      _snack(context, 'Enter the recipient UID.', error: true);
      return;
    }
    final audienceLabel = switch (_audience) { 'all' => 'every Sangaso user', 'seekers' => 'all seekers', 'providers' => 'all providers', _ => 'one user' };
    final ok = await _confirm(context, 'Send announcement?', 'This queued announcement will be sent to $audienceLabel via the existing notification pipeline.');
    if (!ok || !mounted) return;
    setState(() => _sending = true);
    try {
      final n = await widget.api.sendNotification(audience: _audience, uid: _audience == 'user' ? _uidCtrl.text.trim() : null, title: title, message: message);
      if (mounted) _snack(context, 'Announcement queued for $n recipient(s)');
      _titleCtrl.clear(); _bodyCtrl.clear();
      _load();
    } catch (e) {
      if (mounted) _snack(context, 'Send failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSend = widget.can('notifications.send');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (canSend) ...[
            const Text('Send announcement', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text1)),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: _audience,
              decoration: const InputDecoration(labelText: 'Audience', border: OutlineInputBorder(), isDense: true),
              items: const [
                DropdownMenuItem(value: 'all', child: Text('All users (platform-wide)')),
                DropdownMenuItem(value: 'seekers', child: Text('Seekers')),
                DropdownMenuItem(value: 'providers', child: Text('Providers')),
                DropdownMenuItem(value: 'user', child: Text('Single user (by UID)')),
              ],
              onChanged: (v) => setState(() => _audience = v ?? 'all'),
            ),
            if (_audience == 'user') ...[
              const SizedBox(height: 10),
              TextField(controller: _uidCtrl, decoration: const InputDecoration(labelText: 'Recipient UID', border: OutlineInputBorder(), isDense: true)),
            ],
            const SizedBox(height: 10),
            TextField(controller: _titleCtrl, decoration: const InputDecoration(labelText: 'Title', border: OutlineInputBorder(), isDense: true)),
            const SizedBox(height: 10),
            TextField(controller: _bodyCtrl, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Message', border: OutlineInputBorder(), isDense: true)),
            const SizedBox(height: 10),
            ElevatedButton(
              onPressed: _sending ? null : _send,
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
              child: Text(_sending ? 'Sending…' : 'Send announcement'),
            ),
            const SizedBox(height: 20),
          ],
          const Text('Recent notifications', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.text1)),
          const SizedBox(height: 8),
          if (_loading) const _LoadingState(),
          if (_error != null) _ErrorState(message: _error!, onRetry: _load),
          if (!_loading && _rows.isEmpty) const _EmptyState('No notifications yet.'),
          ..._rows.map((n) => _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(_str(n, 'title', 'Notification'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1))),
                  if (_str(n, 'type').isNotEmpty) _chip(_str(n, 'type'), AppColors.info),
                ]),
                if (_str(n, 'message', _str(n, 'body')).isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(_str(n, 'message', _str(n, 'body')), style: const TextStyle(fontSize: 12, color: AppColors.text2)),
                ],
                const SizedBox(height: 4),
                Text(_dateStr(n['createdAt']), style: const TextStyle(fontSize: 11, color: AppColors.text3)),
              ]))),
        ],
      ),
    );
  }
}

// ─── Audit log ────────────────────────────────────────────────────────────────

class _AuditTab extends StatefulWidget {
  const _AuditTab({required this.api});
  final AdminApiService api;
  @override
  State<_AuditTab> createState() => _AuditTabState();
}

class _AuditTabState extends State<_AuditTab> {
  final _ctrl = TextEditingController();
  List<Map<String, dynamic>> _rows = const [];
  bool _loading = true;
  String? _error;
  String _filter = '';

  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final rows = await widget.api.fetchAudit(limit: 200);
      if (mounted) setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final needle = _filter.toLowerCase();
    final filtered = needle.isEmpty
        ? _rows
        : _rows.where((r) => '${r['actorEmail']} ${r['actorUid']} ${r['action']} ${r['targetType']} ${r['targetId']}'.toLowerCase().contains(needle)).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: TextField(
          controller: _ctrl,
          onChanged: (v) => setState(() => _filter = v.trim()),
          decoration: const InputDecoration(hintText: 'Filter by actor, action or target…', prefixIcon: Icon(Icons.search, size: 16), isDense: true, border: OutlineInputBorder(), contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
        ),
      ),
      Expanded(child: _buildList(filtered)),
    ]);
  }

  Widget _buildList(List<Map<String, dynamic>> rows) {
    if (_loading) return const _LoadingState();
    if (_error != null) return _ErrorState(message: _error!, onRetry: _load);
    if (rows.isEmpty) return const _EmptyState('No audit entries match.');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final a = rows[i];
          return _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(_str(a, 'action', 'action'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1))),
              _chip(_dateStr(a['createdAt']), AppColors.text3),
            ]),
            const SizedBox(height: 4),
            Text('${_str(a, 'actorEmail', _str(a, 'actorUid', 'system'))} · ${_str(a, 'actorRole', '')}', style: const TextStyle(fontSize: 11, color: AppColors.text2)),
            Text('${_str(a, 'targetType', '—')}: ${_str(a, 'targetId', '—')}', style: const TextStyle(fontSize: 11, color: AppColors.text3)),
            if (_str(a, 'reason').isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 4), child: Text('Reason: ${_str(a, 'reason')}', style: const TextStyle(fontSize: 11, color: AppColors.text2))),
          ]));
        },
      ),
    );
  }
}
