import '../../community/models/community_models.dart';
import '../constants/admin_permissions.dart';

/// Resolver otorisasi berbasis [UserRoleInfo] dan [CommunityRole] existing.
///
/// - [CommunityRole.superAdmin] otomatis memiliki seluruh permission.
/// - [CommunityRole.admin] hanya memperoleh permission yang eksplisit ada di [UserRoleInfo.permissions].
class AdminPermissionResolver {
  const AdminPermissionResolver._();

  static bool canAccessPanel(UserRoleInfo info) => info.isAdmin;

  static bool isSuperAdmin(UserRoleInfo info) => info.isSuperAdmin;

  static bool hasPermission(UserRoleInfo info, String permission) {
    if (!info.isAdmin) return false;
    if (info.isSuperAdmin) return true;
    return info.hasPermission(permission);
  }

  static bool hasAnyPermission(UserRoleInfo info, Iterable<String> permissions) {
    if (!info.isAdmin) return false;
    if (info.isSuperAdmin) return true;
    for (final perm in permissions) {
      if (info.hasPermission(perm)) return true;
    }
    return false;
  }

  static bool canViewUsers(UserRoleInfo info) =>
      hasPermission(info, AdminPermissions.viewUsers);

  static bool canSuspendUsers(UserRoleInfo info) =>
      hasPermission(info, AdminPermissions.suspendUser);

  static bool canBanUsers(UserRoleInfo info) =>
      hasPermission(info, AdminPermissions.banUser);

  static bool canViewReleases(UserRoleInfo info) =>
      hasPermission(info, AdminPermissions.viewReleases);

  static bool canManageBetaRelease(UserRoleInfo info) =>
      hasPermission(info, AdminPermissions.manageBetaRelease);

  static bool canManagePublicRelease(UserRoleInfo info) =>
      hasPermission(info, AdminPermissions.managePublicRelease);

  static bool canViewAuditLogs(UserRoleInfo info) =>
      hasPermission(info, AdminPermissions.viewAuditLogs);

  static bool canManageSystemConfig(UserRoleInfo info) =>
      hasPermission(info, AdminPermissions.manageSystemConfig);

  /// Role & Permission Management hanya tersedia untuk Super Admin.
  static bool canManageRolesAndPermissions(UserRoleInfo info) => info.isSuperAdmin;

  /// Admin tidak dapat mengelola akun Super Admin maupun dirinya sendiri untuk perubahan peran/moderasi sensitif.
  static bool canManageTargetAccount({
    required UserRoleInfo actorInfo,
    required String? actorUid,
    required String targetUid,
    required CommunityRole targetRole,
  }) {
    if (!actorInfo.isAdmin) return false;
    final cleanActorUid = actorUid?.trim() ?? '';
    if (cleanActorUid.isEmpty) return false;
    if (cleanActorUid == targetUid.trim()) return false;
    if (targetRole == CommunityRole.superAdmin) return false;
    return true;
  }

  /// Perubahan yang melibatkan peran Super Admin memerlukan perlindungan khusus (konfirmasi & audit ketat).
  static bool requiresSuperAdminConfirmation({
    required CommunityRole currentTargetRole,
    required CommunityRole nextTargetRole,
  }) {
    return currentTargetRole == CommunityRole.superAdmin ||
        nextTargetRole == CommunityRole.superAdmin;
  }
}
