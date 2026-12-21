/// Konstanta permission terpusat untuk Admin Panel Leviathan.
///
/// Mempertahankan nama permission komunitas existing agar kompatibel tanpa migrasi paksa.
/// Catatan: Role & Permission Management hanya untuk Super Admin (tidak ada permission untuk Admin).
abstract final class AdminPermissions {
  // Permission komunitas existing (dipertahankan)
  static const String deleteMessage = 'delete_message';
  static const String pinMessage = 'pin_message';
  static const String manageCategories = 'manage_categories';
  static const String manageChat = 'manage_chat';
  static const String manageReports = 'manage_reports';

  // User management (terpisah & independen)
  static const String viewUsers = 'view_users';
  static const String suspendUser = 'suspend_user';
  static const String banUser = 'ban_user';

  // Distribution / Release management (terpisah per kanal)
  static const String viewReleases = 'view_releases';
  static const String manageBetaRelease = 'manage_beta_release';
  static const String managePublicRelease = 'manage_public_release';

  // Security & System
  static const String viewAuditLogs = 'view_audit_logs';
  static const String manageSystemConfig = 'manage_system_config';

  static const Set<String> allAdminAssignablePermissions = {
    deleteMessage,
    pinMessage,
    manageCategories,
    manageChat,
    manageReports,
    viewUsers,
    suspendUser,
    banUser,
    viewReleases,
    manageBetaRelease,
    managePublicRelease,
    viewAuditLogs,
    manageSystemConfig,
  };

  static const Set<String> communityPermissions = {
    deleteMessage,
    pinMessage,
    manageCategories,
    manageChat,
    manageReports,
  };
}
