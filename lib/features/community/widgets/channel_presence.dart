import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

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
  static const _stale = Duration(seconds: 150);

  final _members = FirebaseFirestore.instance.collection('community_members');
  late final _stream = _members
      .where('channelId', isEqualTo: widget.channelId)
      .snapshots();
  Timer? _timer;
  String _username = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    _timer?.cancel();
    _timer = Timer.periodic(_beat, (_) {
      _write(widget.channelId);
      if (mounted) setState(() {});
    });
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();
      _username = doc.data()?['username'] as String? ?? '';
    } catch (_) {}
    if (mounted && _timer != null) await _write(widget.channelId);
  }

  Future<void> _write(String channelId) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final name = user.displayName?.trim() ?? '';
    try {
      await _members.doc(user.uid).set({
        'name': name.length > 60 ? name.substring(0, 60) : name,
        'username': _username,
        'channelId': channelId,
        'lastSeen': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('[presence] $e');
    }
  }

  void _leave() {
    _timer?.cancel();
    _timer = null;
    unawaited(_write(''));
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

  /// Dibandingkan dengan cap waktu server terbaru, bukan jam HP.
  int _count(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final seen = [for (final d in docs) d.data()['lastSeen'] as Timestamp?];
    DateTime? newest;
    for (final t in seen.whereType<Timestamp>()) {
      final at = t.toDate();
      if (newest == null || at.isAfter(newest)) newest = at;
    }
    // null = tulisan milik sendiri yang belum dikonfirmasi server.
    return seen
        .where((t) => t == null || newest!.difference(t.toDate()) < _stale)
        .length;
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
            snap.hasData ? '${_count(snap.data!.docs)} online' : '…',
            style: const TextStyle(fontSize: 11, color: Colors.white60),
          ),
        ],
      ),
    );
  }
}
