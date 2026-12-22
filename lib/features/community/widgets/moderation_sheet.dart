import 'package:flutter/material.dart';
import '../data/community_repository.dart';
import '../models/community_models.dart';

Future<void> showModerationSheet(
  BuildContext context, {
  required CommunityRepository repo,
  required UserRoleInfo role,
  required String targetId,
  required String targetName,
  required String actorId,
  required String actorUsername,
}) {
  final types =
      SanctionType.values.where((t) => role.hasPermission(t.permission)).toList();
  const durations = <String, Duration?>{
    '1 jam': Duration(hours: 1),
    '1 hari': Duration(days: 1),
    '7 hari': Duration(days: 7),
    'Permanen': null,
    'Cabut sanksi': Duration.zero,
  };
  var type = types.first;
  var duration = durations.keys.first;
  var reason = '';
  var busy = false;
  final messenger = ScaffoldMessenger.of(context);

  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => Padding(
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Moderasi @$targetName',
                style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              for (final t in types)
                ChoiceChip(
                  label: Text(t.label),
                  selected: t == type,
                  onSelected: (_) => setState(() => type = t),
                ),
            ]),
            DropdownButton<String>(
              value: duration,
              isExpanded: true,
              items: [
                for (final d in durations.keys)
                  DropdownMenuItem(value: d, child: Text(d)),
              ],
              onChanged: (v) => setState(() => duration = v!),
            ),
            TextField(
              decoration: const InputDecoration(labelText: 'Alasan (wajib)'),
              onChanged: (v) => setState(() => reason = v.trim()),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: reason.length < 3 || busy
                  ? null
                  : () async {
                      setState(() => busy = true);
                      var result = 'Tindakan tersimpan';
                      try {
                        await repo.setSanction(
                          targetId: targetId,
                          type: type,
                          duration: durations[duration],
                          reason: reason,
                          actorId: actorId,
                          actorUsername: actorUsername,
                        );
                      } catch (e) {
                        result = 'Gagal: $e';
                      }
                      if (ctx.mounted) Navigator.pop(ctx);
                      messenger.showSnackBar(SnackBar(content: Text(result)));
                    },
              child: const Text('Terapkan'),
            ),
          ],
        ),
      ),
    ),
  );
}
 
