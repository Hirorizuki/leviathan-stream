import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Waktu terakhir tiap channel dibaca, disimpan di HP per akun.
class ChannelRead {
  static final changes = ValueNotifier<int>(0);

  static String _key(String channelId) =>
      'read_${FirebaseAuth.instance.currentUser?.uid}_$channelId';

  /// Pertama kali: dianggap sudah terbaca sampai sekarang.
  static Future<DateTime> lastRead(String channelId) async {
    final prefs = await SharedPreferences.getInstance();
    var ms = prefs.getInt(_key(channelId));
    if (ms == null) {
      ms = DateTime.now().millisecondsSinceEpoch;
      await prefs.setInt(_key(channelId), ms);
    }
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static Future<void> mark(String channelId, DateTime at) async {
    final prefs = await SharedPreferences.getInstance();
    final ms = at.millisecondsSinceEpoch + 1;
    if (ms <= (prefs.getInt(_key(channelId)) ?? 0)) return;
    await prefs.setInt(_key(channelId), ms);
    changes.value++;
  }
}

/// Bulatan jumlah pesan belum dibaca (maks. 99+).
class UnreadBadge extends StatefulWidget {
  const UnreadBadge({super.key, required this.channelId});
  final String channelId;

  @override
  State<UnreadBadge> createState() => _UnreadBadgeState();
}

class _UnreadBadgeState extends State<UnreadBadge> {
  DateTime? _since;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _stream;

  @override
  void initState() {
    super.initState();
    ChannelRead.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    ChannelRead.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final since = await ChannelRead.lastRead(widget.channelId);
    if (!mounted || since == _since) return;
    setState(() {
      _since = since;
      _stream = FirebaseFirestore.instance
          .collection('community_channels')
          .doc(widget.channelId)
          .collection('messages')
          .where('createdAt', isGreaterThan: Timestamp.fromDate(since))
          .orderBy('createdAt')
          .limit(100)
          .snapshots();
    });
  }

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) {
        final count = (snap.data?.docs ?? const [])
            .where((d) =>
                d.data()['senderId'] != me && d.data()['isDeleted'] != true)
            .length;
        if (count == 0) return const SizedBox.shrink();
        return Container(
          constraints: const BoxConstraints(minWidth: 20),
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            count > 99 ? '99+' : '$count',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      },
    );
  }
}
