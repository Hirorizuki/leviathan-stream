import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/community_providers.dart';
import '../screens/community_chat_screen.dart';
import 'titles.dart';

class NotificationBell extends ConsumerStatefulWidget {
  const NotificationBell({super.key, required this.uid});
  final String uid;

  @override
  ConsumerState<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends ConsumerState<NotificationBell> {
  int _seen = 0;
  late final _stream = FirebaseFirestore.instance
      .collection('user_notifications')
      .doc(widget.uid)
      .collection('items')
      .orderBy('createdAt', descending: true)
      .limit(30)
      .snapshots();
  String get _key => 'notif_seen_${widget.uid}';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _seen = p.getInt(_key) ?? 0);
    });
  }

  int _ms(Object? t) => t is Timestamp ? t.millisecondsSinceEpoch : 0;

  @override
  Widget build(BuildContext context) {
    final channels = ref.watch(communityChannelsProvider).valueOrNull ?? [];
    return StreamBuilder(
      stream: _stream,
      builder: (context, snap) {
        final docs = snap.data?.docs ?? [];
        final unread = docs.where((d) => _ms(d.data()['createdAt']) > _seen).length;
        return IconButton(
          icon: Badge(
            isLabelVisible: unread > 0,
            backgroundColor: Colors.red,
            label: Text('$unread'),
            child: const Icon(Icons.notifications_outlined),
          ),
          onPressed: () async {
            final before = _seen;
            if (docs.isNotEmpty) {
              final latest = _ms(docs.first.data()['createdAt']);
              setState(() => _seen = latest);
              (await SharedPreferences.getInstance()).setInt(_key, latest);
            }
            if (!context.mounted) return;
            showModalBottomSheet(
              context: context,
              showDragHandle: true,
              builder: (sheet) => ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  const Text('Notifikasi',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  if (docs.isEmpty)
                    const ListTile(title: Text('Belum ada notifikasi')),
                  for (final d in docs)
                    () {
                      final n = d.data();
                      final reply = n['type'] == 'reply';
                      final award = n['type'] == 'title';
                      final at = (n['createdAt'] as Timestamp?)?.toDate();
                      final room = channels.where((c) => c.id == n['channelId']);
                      String two(int v) => v.toString().padLeft(2, '0');
                      return Card(
                        color: _ms(n['createdAt']) > before ? Colors.white10 : null,
                        child: ListTile(
                          leading: CircleAvatar(
                              child: Icon(award
                                  ? Icons.workspace_premium
                                  : reply
                                      ? Icons.reply
                                      : Icons.alternate_email)),
                          title: Text(
                              award
                                  ? 'Title baru terbuka'
                                  : '${n['senderName']} ${reply ? 'membalas Anda' : 'menyebut Anda'}',
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                              '${n['text']}\n${room.isEmpty ? '' : '${room.first.name} · '}'
                              '${at == null ? '' : '${two(at.day)}/${two(at.month)} ${two(at.hour)}:${two(at.minute)}'}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis),
                          onTap: award
                              ? () {
                                  Navigator.pop(sheet);
                                  Navigator.of(context).push(MaterialPageRoute(
                                      builder: (_) => const TitleScreen()));
                                }
                              : room.isEmpty
                              ? null
                              : () {
                                  Navigator.pop(sheet);
                                  Navigator.of(context).push(MaterialPageRoute(
                                      builder: (_) => CommunityChatScreen(
                                          channel: room.first)));
                                },
                        ),
                      );
                    }(),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
