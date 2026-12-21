import 'package:flutter/material.dart';

import '../../community/models/community_models.dart';
import '../domain/admin_permission_resolver.dart';
import '../models/admin_nav_group.dart';

class AdminNavShell extends StatelessWidget {
  const AdminNavShell({
    super.key,
    required this.roleInfo,
    required this.groups,
    required this.activeTabId,
    required this.onSelectTab,
    required this.body,
  });

  final UserRoleInfo roleInfo;
  final List<AdminNavGroupSpec> groups;
  final AdminModuleTabId activeTabId;
  final ValueChanged<AdminModuleTabId> onSelectTab;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    if (!AdminPermissionResolver.canAccessPanel(roleInfo) || groups.isEmpty) {
      return body;
    }

    final theme = Theme.of(context);
    final isWide = MediaQuery.sizeOf(context).width >= 840;

    final navPanel = ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
      itemCount: groups.length,
      itemBuilder: (context, groupIndex) {
        final group = groups[groupIndex];
        final tabs = group.allowedTabs(roleInfo);
        if (tabs.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (groupIndex > 0) const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                group.title.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ...tabs.map((tab) {
              final selected = tab.id == activeTabId;
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  selected: selected,
                  selectedTileColor:
                      theme.colorScheme.primary.withValues(alpha: 0.16),
                  title: Text(
                    tab.label,
                    style: TextStyle(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    tab.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                  onTap: () => onSelectTab(tab.id),
                ),
              );
            }),
          ],
        );
      },
    );

    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 276,
            child: Material(
              color: theme.colorScheme.surface,
              child: navPanel,
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ],
      );
    }

    return Column(
      children: [
        SizedBox(
          height: 132,
          child: Material(
            color: theme.colorScheme.surface,
            child: navPanel,
          ),
        ),
        const Divider(height: 1),
        Expanded(child: body),
      ],
    );
  }
}
