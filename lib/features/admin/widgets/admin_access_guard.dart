import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../community/models/community_models.dart';
import '../domain/admin_permission_resolver.dart';
import '../providers/admin_providers.dart';

/// Guard otorisasi UI yang memverifikasi role & permission secara reaktif.
///
/// Menangani `loading`, `error`, `unauthorized` (fail-closed), dan pencabutan
/// permission secara langsung saat tampilan sedang aktif.
class AdminAccessGuard extends ConsumerWidget {
  const AdminAccessGuard({
    super.key,
    this.roleInfo,
    required this.child,
    this.requiredPermission,
    this.anyOfPermissions,
    this.requireSuperAdmin = false,
    this.loadingBuilder,
    this.deniedBuilder,
  });

  /// Opsional override [UserRoleInfo]; jika null, mengikuti [currentUserRoleInfoProvider].
  final UserRoleInfo? roleInfo;
  final String? requiredPermission;
  final Iterable<String>? anyOfPermissions;
  final bool requireSuperAdmin;
  final Widget child;
  final Widget Function(BuildContext context)? loadingBuilder;
  final Widget Function(BuildContext context)? deniedBuilder;

  bool _isAllowed(UserRoleInfo info) {
    if (!AdminPermissionResolver.canAccessPanel(info)) return false;
    if (requireSuperAdmin) {
      return AdminPermissionResolver.canManageRolesAndPermissions(info);
    }
    if (requiredPermission != null && requiredPermission!.isNotEmpty) {
      return AdminPermissionResolver.hasPermission(info, requiredPermission!);
    }
    if (anyOfPermissions != null && anyOfPermissions!.isNotEmpty) {
      return AdminPermissionResolver.hasAnyPermission(info, anyOfPermissions!);
    }
    return true;
  }

  Widget _defaultLoading(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: CircularProgressIndicator(),
      ),
    );
  }

  Widget _defaultDenied(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lock_outline,
              size: 40,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 12),
            const Text(
              'Akses Ditolak',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              'Akun Anda tidak memiliki izin yang sesuai untuk mengakses bagian ini.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (roleInfo != null) {
      final safe = normalizeSafeRoleInfo(roleInfo);
      if (_isAllowed(safe)) return child;
      return deniedBuilder != null ? deniedBuilder!(context) : _defaultDenied(context);
    }

    final roleAsync = ref.watch(currentUserRoleInfoProvider);
    return roleAsync.when(
      loading: () =>
          loadingBuilder != null ? loadingBuilder!(context) : _defaultLoading(context),
      error: (_, __) =>
          deniedBuilder != null ? deniedBuilder!(context) : _defaultDenied(context),
      data: (info) {
        final safe = normalizeSafeRoleInfo(info);
        if (_isAllowed(safe)) return child;
        return deniedBuilder != null
            ? deniedBuilder!(context)
            : _defaultDenied(context);
      },
    );
  }
}
