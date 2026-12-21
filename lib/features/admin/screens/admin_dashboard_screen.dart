import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../community/models/community_models.dart';
import '../constants/admin_permissions.dart';
import '../domain/admin_permission_resolver.dart';
import '../models/admin_nav_group.dart';
import '../providers/admin_providers.dart';
import '../widgets/admin_access_guard.dart';
import '../widgets/admin_nav_shell.dart';

class AdminDashboardScreen extends ConsumerWidget {
  const AdminDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roleAsync = ref.watch(currentUserRoleInfoProvider);
    final canAccess = ref.watch(canAccessAdminPanelProvider);
    final roleInfo = ref.watch(effectiveAdminRoleProvider);
    final groups = ref.watch(visibleAdminGroupsProvider);
    final activeTabId = ref.watch(resolvedActiveAdminTabProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin Panel'),
      ),
      body: roleAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => _UnauthorizedPanelView(
          message: 'Tidak dapat memverifikasi status otorisasi akun.',
          onBack: () => Navigator.of(context).maybePop(),
        ),
        data: (_) {
          if (!canAccess || groups.isEmpty) {
            return _UnauthorizedPanelView(
              message:
                  'Akses Admin Panel dibatasi untuk akun Admin atau Super Admin yang aktif.',
              onBack: () => Navigator.of(context).maybePop(),
            );
          }

          return AdminNavShell(
            roleInfo: roleInfo,
            groups: groups,
            activeTabId: activeTabId,
            onSelectTab: (tabId) {
              ref.read(selectedAdminTabProvider.notifier).selectTab(tabId);
            },
            body: _ActiveModuleContainer(
              tabId: activeTabId,
              roleInfo: roleInfo,
            ),
          );
        },
      ),
    );
  }
}

class _UnauthorizedPanelView extends StatelessWidget {
  const _UnauthorizedPanelView({
    required this.message,
    required this.onBack,
  });

  final String message;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.shield_outlined,
              size: 48,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 12),
            const Text(
              'Akses Tidak Diizinkan',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: onBack,
              child: const Text('Kembali'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActiveModuleContainer extends StatelessWidget {
  const _ActiveModuleContainer({
    required this.tabId,
    required this.roleInfo,
  });

  final AdminModuleTabId tabId;
  final UserRoleInfo roleInfo;

  @override
  Widget build(BuildContext context) {
    switch (tabId) {
      case AdminModuleTabId.dashboard:
        return AdminAccessGuard(
          roleInfo: roleInfo,
          child: _DashboardOverviewPlaceholder(roleInfo: roleInfo),
        );
      case AdminModuleTabId.userManagement:
        return AdminAccessGuard(
          roleInfo: roleInfo,
          anyOfPermissions: const [
            AdminPermissions.viewUsers,
            AdminPermissions.suspendUser,
            AdminPermissions.banUser,
          ],
          child: _ModulePlaceholderCard(
            groupLabel: 'User & Community',
            title: 'User Management',
            description:
                'Kerangka modul manajemen pengguna. Izin suspend dan ban dipisahkan secara eksplisit.',
            capabilities: [
              'Lihat pengguna (${AdminPermissionResolver.canViewUsers(roleInfo) ? 'Diizinkan' : 'Tidak ada izin'})',
              'Suspend akun (${AdminPermissionResolver.canSuspendUsers(roleInfo) ? 'Diizinkan' : 'Tidak ada izin'})',
              'Ban akun (${AdminPermissionResolver.canBanUsers(roleInfo) ? 'Diizinkan' : 'Tidak ada izin'})',
            ],
          ),
        );
      case AdminModuleTabId.communityModeration:
        return AdminAccessGuard(
          roleInfo: roleInfo,
          anyOfPermissions: AdminPermissions.communityPermissions,
          child: const _ModulePlaceholderCard(
            groupLabel: 'User & Community',
            title: 'Community Moderation',
            description:
                'Kerangka modul moderasi komunitas berbasis izin komunitas yang sudah ada.',
            capabilities: [
              'Moderasi pesan, kategori, dan chat mengikuti permission komunitas existing.',
            ],
          ),
        );
      case AdminModuleTabId.reportManagement:
        return AdminAccessGuard(
          roleInfo: roleInfo,
          requiredPermission: AdminPermissions.manageReports,
          child: const _ModulePlaceholderCard(
            groupLabel: 'User & Community',
            title: 'Report Management',
            description:
                'Kerangka modul penanganan laporan komunitas (memerlukan izin manage_reports).',
            capabilities: [
              'Antrean dan status laporan pengguna/konten (placeholder Fase 3).',
            ],
          ),
        );
      case AdminModuleTabId.releaseManagement:
        return AdminAccessGuard(
          roleInfo: roleInfo,
          anyOfPermissions: const [
            AdminPermissions.viewReleases,
            AdminPermissions.manageBetaRelease,
            AdminPermissions.managePublicRelease,
          ],
          child: _ReleasePlaceholderCard(roleInfo: roleInfo),
        );
      case AdminModuleTabId.auditLogs:
        return AdminAccessGuard(
          roleInfo: roleInfo,
          requiredPermission: AdminPermissions.viewAuditLogs,
          child: const _ModulePlaceholderCard(
            groupLabel: 'Security',
            title: 'Audit Logs',
            description:
                'Kerangka tampilan audit log administratif (memerlukan izin view_audit_logs).',
            capabilities: [
              'Riwayat tindakan administratif bersifat append-only (placeholder Fase 3).',
            ],
          ),
        );
      case AdminModuleTabId.roleAndPermissionManagement:
        return AdminAccessGuard(
          roleInfo: roleInfo,
          requireSuperAdmin: true,
          child: const _ModulePlaceholderCard(
            groupLabel: 'Security',
            title: 'Role & Permission Management',
            description:
                'Kerangka pengaturan peran dan permission khusus Super Admin.',
            capabilities: [
              'Hanya tersedia untuk peran super_admin.',
            ],
          ),
        );
      case AdminModuleTabId.systemConfiguration:
        return AdminAccessGuard(
          roleInfo: roleInfo,
          requiredPermission: AdminPermissions.manageSystemConfig,
          child: const _ModulePlaceholderCard(
            groupLabel: 'System',
            title: 'System Configuration',
            description:
                'Kerangka konfigurasi sistem (memerlukan izin manage_system_config).',
            capabilities: [
              'Pengaturan konfigurasi sistem non-rilis (placeholder Fase 3).',
            ],
          ),
        );
    }
  }
}

class _DashboardOverviewPlaceholder extends StatelessWidget {
  const _DashboardOverviewPlaceholder({required this.roleInfo});

  final UserRoleInfo roleInfo;

  @override
  Widget build(BuildContext context) {
    final roleLabel = roleInfo.isSuperAdmin ? 'Super Admin' : 'Admin';
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _ModulePlaceholderCard(
          groupLabel: 'Overview',
          title: 'Dashboard ($roleLabel)',
          description:
              'Ringkasan sesi administratif aktif dan modul yang tersedia sesuai izin akun saat ini.',
          capabilities: [
            'Peran aktif: $roleLabel',
            'Akses penuh semua izin: ${roleInfo.isSuperAdmin ? 'Ya' : 'Tidak (berbasis izin eksplisit)'}',
          ],
        ),
      ],
    );
  }
}

class _ReleasePlaceholderCard extends StatelessWidget {
  const _ReleasePlaceholderCard({required this.roleInfo});

  final UserRoleInfo roleInfo;

  @override
  Widget build(BuildContext context) {
    final canView = AdminPermissionResolver.canViewReleases(roleInfo);
    final canBeta = AdminPermissionResolver.canManageBetaRelease(roleInfo);
    final canPublic = AdminPermissionResolver.canManagePublicRelease(roleInfo);

    return _ModulePlaceholderCard(
      groupLabel: 'Distribution',
      title: 'Release Management',
      description:
          'Kerangka distribusi rilis dengan pemisahan akses kanal Beta dan Public.',
      capabilities: [
        'Lihat rilis: ${canView ? 'Diizinkan' : 'Tidak ada izin'}',
        'Kanal Beta (manage_beta_release): ${canBeta ? 'Diizinkan' : 'Tidak ada izin'}',
        'Kanal Public (manage_public_release): ${canPublic ? 'Diizinkan' : 'Tidak ada izin'}',
      ],
    );
  }
}

class _ModulePlaceholderCard extends StatelessWidget {
  const _ModulePlaceholderCard({
    required this.groupLabel,
    required this.title,
    required this.description,
    required this.capabilities,
  });

  final String groupLabel;
  final String title;
  final String description;
  final List<String> capabilities;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  groupLabel.toUpperCase(),
                  style: theme.textTheme.labelSmall?.copyWith(
                    letterSpacing: 0.8,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(description),
                const SizedBox(height: 14),
                ...capabilities.map(
                  (item) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_outline, size: 16),
                        const SizedBox(width: 8),
                        Expanded(child: Text(item)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
