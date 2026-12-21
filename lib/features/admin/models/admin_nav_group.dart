import '../../community/models/community_models.dart';
import '../constants/admin_permissions.dart';
import '../domain/admin_permission_resolver.dart';

enum AdminNavGroupId {
  overview,
  userAndCommunity,
  distribution,
  security,
  system,
}

enum AdminModuleTabId {
  dashboard,
  userManagement,
  communityModeration,
  reportManagement,
  releaseManagement,
  auditLogs,
  roleAndPermissionManagement,
  systemConfiguration,
}

class AdminNavTabSpec {
  const AdminNavTabSpec({
    required this.id,
    required this.groupId,
    required this.label,
    required this.subtitle,
    this.requiredPermission,
    this.anyOfPermissions = const [],
    this.requireSuperAdmin = false,
    this.isBetaScoped = false,
    this.isPublicScoped = false,
  });

  final AdminModuleTabId id;
  final AdminNavGroupId groupId;
  final String label;
  final String subtitle;
  final String? requiredPermission;
  final List<String> anyOfPermissions;
  final bool requireSuperAdmin;
  final bool isBetaScoped;
  final bool isPublicScoped;

  bool isAllowed(UserRoleInfo roleInfo) {
    if (!AdminPermissionResolver.canAccessPanel(roleInfo)) return false;
    if (id == AdminModuleTabId.dashboard) return true;
    if (requireSuperAdmin) {
      return AdminPermissionResolver.canManageRolesAndPermissions(roleInfo);
    }
    if (requiredPermission != null && requiredPermission!.isNotEmpty) {
      return AdminPermissionResolver.hasPermission(roleInfo, requiredPermission!);
    }
    if (anyOfPermissions.isNotEmpty) {
      return AdminPermissionResolver.hasAnyPermission(roleInfo, anyOfPermissions);
    }
    return false;
  }
}

class AdminNavGroupSpec {
  const AdminNavGroupSpec({
    required this.id,
    required this.title,
    required this.tabs,
  });

  final AdminNavGroupId id;
  final String title;
  final List<AdminNavTabSpec> tabs;

  List<AdminNavTabSpec> allowedTabs(UserRoleInfo roleInfo) {
    return tabs.where((t) => t.isAllowed(roleInfo)).toList(growable: false);
  }
}

abstract final class AdminNavigationCatalog {
  static const List<AdminNavTabSpec> allTabs = [
    AdminNavTabSpec(
      id: AdminModuleTabId.dashboard,
      groupId: AdminNavGroupId.overview,
      label: 'Dashboard',
      subtitle: 'Ringkasan status panel sesuai izin aktif',
    ),
    AdminNavTabSpec(
      id: AdminModuleTabId.userManagement,
      groupId: AdminNavGroupId.userAndCommunity,
      label: 'User Management',
      subtitle: 'Akses daftar, suspend, dan ban akun pengguna',
      anyOfPermissions: [
        AdminPermissions.viewUsers,
        AdminPermissions.suspendUser,
        AdminPermissions.banUser,
      ],
    ),
    AdminNavTabSpec(
      id: AdminNavGroupId.communityModeration,
      groupId: AdminNavGroupId.userAndCommunity,
      label: 'Community Moderation',
      subtitle: 'Moderasi pesan, kategori, dan ruang obrolan komunitas',
      anyOfPermissions: [
        AdminPermissions.deleteMessage,
        AdminPermissions.pinMessage,
        AdminPermissions.manageCategories,
        AdminPermissions.manageChat,
      ],
    ),
    AdminNavTabSpec(
      id: AdminNavGroupId.reportManagement,
      groupId: AdminNavGroupId.userAndCommunity,
      label: 'Report Management',
      subtitle: 'Penanganan laporan pengguna dan konten komunitas',
      requiredPermission: AdminPermissions.manageReports,
    ),
    AdminNavTabSpec(
      id: AdminNavGroupId.releaseManagement,
      groupId: AdminNavGroupId.distribution,
      label: 'Release Management',
      subtitle: 'Distribusi rilis kanal Beta dan Public secara terpisah',
      anyOfPermissions: [
        AdminPermissions.viewReleases,
        AdminPermissions.manageBetaRelease,
        AdminPermissions.managePublicRelease,
      ],
    ),
    AdminNavTabSpec(
      id: AdminNavGroupId.auditLogs,
      groupId: AdminNavGroupId.security,
      label: 'Audit Logs',
      subtitle: 'Pemantauan jejak aktivitas administratif',
      requiredPermission: AdminPermissions.viewAuditLogs,
    ),
    AdminNavTabSpec(
      id: AdminNavGroupId.roleAndPermissionManagement,
      groupId: AdminNavGroupId.security,
      label: 'Role & Permission Management',
      subtitle: 'Pengaturan peran dan izin khusus Super Admin',
      requireSuperAdmin: true,
    ),
    AdminNavTabSpec(
      id: AdminNavGroupId.systemConfiguration,
      groupId: AdminNavGroupId.system,
      label: 'System Configuration',
      subtitle: 'Pengaturan mode pemeliharaan dan konfigurasi sistem',
      requiredPermission: AdminPermissions.manageSystemConfig,
    ),
  ];

  static const List<AdminNavGroupSpec> groups = [
    AdminNavGroupSpec(
      id: AdminNavGroupId.overview,
      title: 'Overview',
      tabs: [
        AdminNavTabSpec(
          id: AdminModuleTabId.dashboard,
          groupId: AdminNavGroupId.overview,
          label: 'Dashboard',
          subtitle: 'Ringkasan status panel sesuai izin aktif',
        ),
      ],
    ),
    AdminNavGroupSpec(
      id: AdminNavGroupId.userAndCommunity,
      title: 'User & Community',
      tabs: [
        AdminNavTabSpec(
          id: AdminModuleTabId.userManagement,
          groupId: AdminNavGroupId.userAndCommunity,
          label: 'User Management',
          subtitle: 'Akses daftar, suspend, dan ban akun pengguna',
          anyOfPermissions: [
            AdminPermissions.viewUsers,
            AdminPermissions.suspendUser,
            AdminPermissions.banUser,
          ],
        ),
        AdminNavTabSpec(
          id: AdminNavGroupId.communityModeration,
          groupId: AdminNavGroupId.userAndCommunity,
          label: 'Community Moderation',
          subtitle: 'Moderasi pesan, kategori, dan ruang obrolan komunitas',
          anyOfPermissions: [
            AdminPermissions.deleteMessage,
            AdminPermissions.pinMessage,
            AdminPermissions.manageCategories,
            AdminPermissions.manageChat,
          ],
        ),
        AdminNavTabSpec(
          id: AdminNavGroupId.reportManagement,
          groupId: AdminNavGroupId.userAndCommunity,
          label: 'Report Management',
          subtitle: 'Penanganan laporan pengguna dan konten komunitas',
          requiredPermission: AdminPermissions.manageReports,
        ),
      ],
    ),
    AdminNavGroupSpec(
      id: AdminNavGroupId.distribution,
      title: 'Distribution',
      tabs: [
        AdminNavTabSpec(
          id: AdminModuleTabId.releaseManagement,
          groupId: AdminNavGroupId.distribution,
          label: 'Release Management',
          subtitle: 'Distribusi rilis kanal Beta dan Public secara terpisah',
          anyOfPermissions: [
            AdminPermissions.viewReleases,
            AdminPermissions.manageBetaRelease,
            AdminPermissions.managePublicRelease,
          ],
        ),
      ],
    ),
    AdminNavGroupSpec(
      id: AdminNavGroupId.security,
      title: 'Security',
      tabs: [
        AdminNavTabSpec(
          id: AdminModuleTabId.auditLogs,
          groupId: AdminNavGroupId.security,
          label: 'Audit Logs',
          subtitle: 'Pemantauan jejak aktivitas administratif',
          requiredPermission: AdminPermissions.viewAuditLogs,
        ),
        AdminNavTabSpec(
          id: AdminNavGroupId.roleAndPermissionManagement,
          groupId: AdminNavGroupId.security,
          label: 'Role & Permission Management',
          subtitle: 'Pengaturan peran dan izin khusus Super Admin',
          requireSuperAdmin: true,
        ),
      ],
    ),
    AdminNavGroupSpec(
      id: AdminNavGroupId.system,
      title: 'System',
      tabs: [
        AdminNavTabSpec(
          id: AdminModuleTabId.systemConfiguration,
          groupId: AdminNavGroupId.system,
          label: 'System Configuration',
          subtitle: 'Pengaturan mode pemeliharaan dan konfigurasi sistem',
          requiredPermission: AdminPermissions.manageSystemConfig,
        ),
      ],
    ),
  ];

  static List<AdminNavGroupSpec> visibleGroups(UserRoleInfo roleInfo) {
    if (!AdminPermissionResolver.canAccessPanel(roleInfo)) {
      return const [];
    }
    return groups
        .where((g) => g.allowedTabs(roleInfo).isNotEmpty)
        .toList(growable: false);
  }

  static List<AdminNavTabSpec> visibleTabs(UserRoleInfo roleInfo) {
    return visibleGroups(roleInfo)
        .expand((g) => g.allowedTabs(roleInfo))
        .toList(growable: false);
  }
}
