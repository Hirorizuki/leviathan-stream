
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/community_providers.dart';
import 'community_chat_screen.dart';
import 'admin_panel_screen.dart';

class CommunityHubScreen extends ConsumerWidget {
  const CommunityHubScreen({super.key});

  IconData _iconForType(String type) {
    switch (type) {
      case 'anime':
        return Icons.live_tv_rounded;
      case 'donghua':
        return Icons.auto_awesome_rounded;
      case 'announcement':
        return Icons.campaign_rounded;
      default:
        return Icons.forum_rounded;
    }
  }

  Future<void> _deleteRoom(BuildContext context, String id, String name) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Hapus room "$name"?'),
        content: const Text('Room dan isinya tidak bisa diakses lagi dari aplikasi.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true) return;
    final user = FirebaseAuth.instance.currentUser!;
    final db = FirebaseFirestore.instance;
    final batch = db.batch()
      ..delete(db.collection('community_channels').doc(id))
      ..set(db.collection('admin_audit_logs').doc(), {
        'actorId': user.uid,
        'actorUsername': (user.email ?? 'admin').split('@').first,
        'action': 'delete_category',
        'targetId': id,
        'createdAt': FieldValue.serverTimestamp(),
      });
    try {
      await batch.commit();
      messenger.showSnackBar(const SnackBar(content: Text('Room dihapus')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Gagal: $e')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channelsAsync = ref.watch(communityChannelsProvider);
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final role = ref.watch(userRoleProvider(uid)).valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Komunitas Leviathan'),
        centerTitle: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_outlined),
            onPressed: () => showModalBottomSheet(
              context: context,
              builder: (_) => StreamBuilder(
                stream: FirebaseFirestore.instance
                    .collection('user_notifications')
                    .doc(uid)
                    .collection('items')
                    .orderBy('createdAt', descending: true)
                    .limit(30)
                    .snapshots(),
                builder: (_, snap) => ListView(children: [
                  if (snap.data?.docs.isEmpty ?? false)
                    const ListTile(title: Text('Belum ada notifikasi')),
                  for (final d in snap.data?.docs ?? [])
                    ListTile(
                      title: Text(
                          '${d['senderName']} ${d['type'] == 'reply' ? 'membalas Anda' : 'menyebut Anda'}'),
                      subtitle: Text('${d['text']}'),
                    ),
                ]),
              ),
            ),
          ),
          if (role?.isAdmin ?? false)
            IconButton(
              icon: const Icon(Icons.admin_panel_settings_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => AdminPanelScreen(
                      isSuperAdmin: role!.isSuperAdmin,
                      canCategories: role.hasPermission('manage_categories')))),
            ),
        ],
      ),
      body: channelsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Text('Gagal memuat kategori: $err'),
        ),
        data: (channels) {
          if (channels.isEmpty) {
            return const Center(
              child: Text('Belum ada ruang chat tersedia.'),
            );
          }

          return ListView.separated(
            itemCount: channels.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final ch = channels[index];
              return ListTile(
                leading: CircleAvatar(
                  child: Icon(_iconForType(ch.type)),
                ),
                title: Row(
                  children: [
                    Text(
                      ch.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (ch.writeRole == 'admin') ...[
                      const SizedBox(width: 6),
                      const Icon(Icons.verified_user_rounded, size: 15),
                    ],
                  ],
                ),
                subtitle: Text(
                  ch.lastMessageText.isNotEmpty
                      ? '${ch.lastSenderName}: ${ch.lastMessageText}'
                      : ch.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: ch.isLocked
                    ? const Icon(Icons.lock_rounded, size: 18)
                    : const Icon(Icons.chevron_right_rounded),
                onLongPress: (role?.hasPermission('manage_categories') ?? false)
                    ? () => _deleteRoom(context, ch.id, ch.name)
                    : null,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CommunityChatScreen(channel: ch),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
