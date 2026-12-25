import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

/// Tulis kehadiran sendiri. [channelId] kosong = tidak sedang di channel.
Future<void> writePresence(String channelId) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return;
  final db = FirebaseFirestore.instance;
  final name = user.displayName?.trim() ?? '';
  try {
    final me = await db.collection('users').doc(user.uid).get();
    await db.collection('community_members').doc(user.uid).set({
      'name': name.length > 60 ? name.substring(0, 60) : name,
      'username': me.data()?['username'] as String? ?? '',
      'channelId': channelId,
      'lastSeen': FieldValue.serverTimestamp(),
    });
  } catch (e) {
    debugPrint('[presence] $e');
  }
}

/// Jumlah online di [channelId], dibandingkan dengan cap waktu server
/// terbaru di [docs] (bukan jam HP).
int onlineCount(
  List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  String channelId,
) {
  DateTime? newest;
  for (final d in docs) {
    final at = (d.data()['lastSeen'] as Timestamp?)?.toDate();
    if (at != null && (newest == null || at.isAfter(newest))) newest = at;
  }
  return docs.where((d) {
    if (d.data()['channelId'] != channelId) return false;
    final at = (d.data()['lastSeen'] as Timestamp?)?.toDate();
    // null = tulisan sendiri yang belum dikonfirmasi server.
    return at == null || newest!.difference(at).inSeconds < 150;
  }).length;
}

/// Titik hijau + jumlah orang yang sedang membuka channel ini.
/// Selama terpasang dan aplikasi di depan, menulis tanda hadir tiap 60 detik.
class ChannelPresence extends StatefulWidget {
  const ChannelPresence({super.key, required this.channelId});
  final String channelId;

  @override
  State<ChannelPresence> createState() => _ChannelPresenceState();
}

class _ChannelPresenceState extends State<ChannelPresence>
    with WidgetsBindingObserver {
  static const _beat = Duration(seconds: 60);

  final _members = FirebaseFirestore.instance.collection('community_members');
  late final _stream = _members
      .where('channelId', isEqualTo: widget.channelId)
      .snapshots();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(_beat, (_) {
      writePresence(widget.channelId);
      if (mounted) setState(() {});
    });
    unawaited(writePresence(widget.channelId));
  }

  void _leave() {
    _timer?.cancel();
    _timer = null;
    unawaited(writePresence(''));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _leave();
    if (state == AppLifecycleState.resumed && _timer == null) _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: Colors.greenAccent,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            snap.hasData ? '${onlineCount(snap.data!.docs, widget.channelId)} online' : '…',
            style: const TextStyle(fontSize: 11, color: Colors.white60),
          ),
        ],
      ),
    );
  }
}
