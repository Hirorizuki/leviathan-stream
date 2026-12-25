import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/community_providers.dart';
import 'community_chat_screen.dart';
import 'admin_panel_screen.dart';
import '../../nobar/nobar_lobby_screen.dart';
import '../widgets/titles.dart';
import '../widgets/notification_bell.dart';
import '../widgets/channel_presence.dart';
import '../widgets/unread_badge.dart';
import '../models/community_models.dart';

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
        title: const Text('Komunitas'),
        centerTitle: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.workspace_premium_outlined),
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const TitleScreen())),
          ),
          if (uid.isNotEmpty) NotificationBell(key: ValueKey(uid), uid: uid),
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

          return _ChannelList(
            channels: channels,
            iconFor: _iconForType,
            onLongPress: (role?.hasPermission('manage_categories') ?? false)
                ? (ch) => _deleteRoom(context, ch.id, ch.name)
                : null,
          );
        },
      ),
    );
  }
}

class _ChannelList extends StatefulWidget {
  const _ChannelList({
    required this.channels,
    required this.iconFor,
    this.onLongPress,
  });

  final List<CommunityChannel> channels;
  final IconData Function(String type) iconFor;
  final void Function(CommunityChannel channel)? onLongPress;

  @override
  State<_ChannelList> createState() => _ChannelListState();
}

class _ChannelListState extends State<_ChannelList> {
  final _members = FirebaseFirestore.instance
      .collection('community_members')
      .orderBy('lastSeen', descending: true)
      .limit(200)
      .snapshots();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Cap waktu sendiri jadi patokan "sekarang" untuk hitungan online.
    writePresence('');
    _timer = Timer.periodic(const Duration(seconds: 60), (_) {
      // Saat halaman channel terbuka, biar halaman itu yang menulis.
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        writePresence('');
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _time(DateTime? at) {
    if (at == null) return '';
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(at.year, at.month, at.day))
        .inDays;
    String two(int n) => n.toString().padLeft(2, '0');
    if (days <= 0) return '${two(at.hour)}.${two(at.minute)}';
    if (days == 1) return 'Kemarin';
    return '${two(at.day)}/${two(at.month)}';
  }

  Widget _card({required VoidCallback onTap, VoidCallback? onLongPress, required Widget child}) =>
      Card(
        margin: const EdgeInsets.only(bottom: 10),
        color: Colors.white.withValues(alpha: 0.05),
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(padding: const EdgeInsets.all(14), child: child),
        ),
      );

  Widget _icon(IconData icon, Color color) => Container(
    width: 46,
    height: 46,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Icon(icon, color: color),
  );

  void _open(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  Widget _channel(
    CommunityChannel ch,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> members,
  ) {
    final announce = ch.writeRole == 'admin';
    final preview = ch.lastMessageText.isNotEmpty
        ? '${ch.lastSenderName}: ${ch.lastMessageText}'
        : ch.description.isNotEmpty
            ? ch.description
            : announce ? 'Pengumuman resmi' : 'Belum ada pesan';
    const muted = TextStyle(fontSize: 12, color: Colors.white60);
    return _card(
      onTap: () => _open(CommunityChatScreen(channel: ch)),
      onLongPress: widget.onLongPress == null
          ? null
          : () => widget.onLongPress!(ch),
      child: Row(
        children: [
          _icon(
            announce ? Icons.campaign_rounded : widget.iconFor(ch.type),
            announce ? Colors.amber : const Color(0xFF9B5CFF),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        ch.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (announce) ...[
                      const SizedBox(width: 6),
                      const Icon(Icons.verified_user_rounded, size: 15),
                    ],
                    if (ch.isLocked) ...[
                      const SizedBox(width: 6),
                      const Icon(Icons.lock_rounded, size: 15),
                    ],
                    const Spacer(),
                    Text(_time(ch.lastMessageAt), style: muted),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muted.copyWith(fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 8),
                    UnreadBadge(key: ValueKey(ch.id), channelId: ch.id),
                  ],
                ),
                const SizedBox(height: 4),
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(
                        text: '● ',
                        style: TextStyle(color: Colors.greenAccent),
                      ),
                      TextSpan(text: '${onlineCount(members, ch.id)} online'),
                    ],
                  ),
                  style: muted.copyWith(fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _members,
      builder: (context, snap) {
        final members = snap.data?.docs ?? const [];
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _card(
              onTap: () => _open(const NobarLobbyScreen()),
              child: Row(
                children: [
                  _icon(Icons.live_tv_rounded, const Color(0xFF5865F2)),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Nonton bareng',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Buat room atau gabung',
                          style: TextStyle(fontSize: 12, color: Colors.white60),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Text(
                'CHANNEL',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.2,
                  color: Colors.white54,
                ),
              ),
            ),
            for (final ch in widget.channels) _channel(ch, members),
          ],
        );
      },
    );
  }
}
