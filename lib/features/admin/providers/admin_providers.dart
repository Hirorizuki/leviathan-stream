import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_service.dart';
import '../../community/models/community_models.dart';
import '../../community/providers/community_providers.dart';
import '../../profile/providers/profile_providers.dart';
import '../domain/admin_permission_resolver.dart';
import '../models/admin_nav_group.dart';

/// Fail-closed helper untuk memastikan nilai [UserRoleInfo] aman saat invalid/error/logout.
UserRoleInfo normalizeSafeRoleInfo(UserRoleInfo? raw) {
  if (raw == null) return const UserRoleInfo();
  final validRole = raw.role;
  if (validRole == CommunityRole.user) {
    return const UserRoleInfo(role: CommunityRole.user, permissions: []);
  }
  final cleanPermissions = raw.permissions
      .where((p) => p.trim().isNotEmpty)
      .toSet()
      .toList(growable: false);
  return UserRoleInfo(
    role: validRole,
    permissions: cleanPermissions,
  );
}

/// Stream reaktif [AsyncValue<UserRoleInfo>] yang menggabungkan status autentikasi
/// dan dokumen `user_roles/{uid}` existing tanpa stream duplikat.
final currentUserRoleInfoProvider = Provider<AsyncValue<UserRoleInfo>>((ref) {
  final authAsync = ref.watch(authStateChangesProvider);

  return authAsync.when(
    loading: () => const AsyncValue<UserRoleInfo>.loading(),
    error: (err, st) => AsyncValue<UserRoleInfo>.error(err, st),
    data: (user) {
      final uid = user?.uid.trim() ?? '';
      if (uid.isEmpty) {
        return const AsyncValue<UserRoleInfo>.data(UserRoleInfo());
      }

      final roleAsync = ref.watch(userRoleProvider(uid));
      return roleAsync.when(
        loading: () => const AsyncValue<UserRoleInfo>.loading(),
        error: (err, st) => AsyncValue<UserRoleInfo>.error(err, st),
        data: (info) => AsyncValue<UserRoleInfo>.data(normalizeSafeRoleInfo(info)),
      );
    },
  );
});

/// Nilai [UserRoleInfo] aman untuk evaluasi permission (fail-closed saat loading/error/logout).
final effectiveAdminRoleProvider = Provider<UserRoleInfo>((ref) {
  final roleAsync = ref.watch(currentUserRoleInfoProvider);
  return roleAsync.maybeWhen(
    data: normalizeSafeRoleInfo,
    orElse: () => const UserRoleInfo(),
  );
});

/// Menandakan apakah sesi saat ini terautentikasi, aktif (tidak banned/suspended),
/// dan memiliki akses panel (`admin` / `super_admin`).
final canAccessAdminPanelProvider = Provider<bool>((ref) {
  final authAsync = ref.watch(authStateChangesProvider);
  final isSignedIn = authAsync.maybeWhen(
    data: (user) => user != null && user.uid.trim().isNotEmpty,
    orElse: () => false,
  );
  if (!isSignedIn) return false;

  final statsAsync = ref.watch(userProfileStatsProvider);
  final isActiveAccount = statsAsync.maybeWhen(
    data: (stats) => stats != null && !stats.isBanned && !stats.isSuspended,
    orElse: () => false,
  );
  if (!isActiveAccount) return false;

  final roleInfo = ref.watch(effectiveAdminRoleProvider);
  return AdminPermissionResolver.canAccessPanel(roleInfo);
});

final visibleAdminGroupsProvider = Provider<List<AdminNavGroupSpec>>((ref) {
  final canAccess = ref.watch(canAccessAdminPanelProvider);
  if (!canAccess) return const [];
  final roleInfo = ref.watch(effectiveAdminRoleProvider);
  return AdminNavigationCatalog.visibleGroups(roleInfo);
});

final visibleAdminTabsProvider = Provider<List<AdminNavTabSpec>>((ref) {
  final canAccess = ref.watch(canAccessAdminPanelProvider);
  if (!canAccess) return const [];
  final roleInfo = ref.watch(effectiveAdminRoleProvider);
  return AdminNavigationCatalog.visibleTabs(roleInfo);
});

class AdminSelectedTabNotifier extends Notifier<AdminModuleTabId> {
  @override
  AdminModuleTabId build() => AdminModuleTabId.dashboard;

  void selectTab(AdminModuleTabId tabId) {
    state = tabId;
  }

  void resetToDashboard() {
    state = AdminModuleTabId.dashboard;
  }
}

final selectedAdminTabProvider =
    NotifierProvider<AdminSelectedTabNotifier, AdminModuleTabId>(
  AdminSelectedTabNotifier.new,
);

/// Tab aktif yang selalu tervalidasi terhadap permission saat ini.
/// Jika tab yang dipilih kehilangan izin atau tidak lagi tersedia, otomatis fallback
/// ke tab pertama yang diizinkan (prioritas Dashboard).
final resolvedActiveAdminTabProvider = Provider<AdminModuleTabId>((ref) {
  final tabs = ref.watch(visibleAdminTabsProvider);
  if (tabs.isEmpty) return AdminModuleTabId.dashboard;

  final requested = ref.watch(selectedAdminTabProvider);
  final stillAllowed = tabs.any((t) => t.id == requested);
  if (stillAllowed) return requested;

  final dashboard = tabs.where((t) => t.id == AdminModuleTabId.dashboard);
  if (dashboard.isNotEmpty) return dashboard.first.id;
  return tabs.first.id;
});
