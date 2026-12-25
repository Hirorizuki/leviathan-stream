import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// Harus sama dengan daftar di firestore.rules.
const kTrailEmojis = ['🔥', '😂', '😮', '👏', '❤️'];

CollectionReference<Map<String, dynamic>> _marks(String episodeId) =>
    FirebaseFirestore.instance
        .collection('episode_trails')
        .doc(episodeId.replaceAll('/', '_'))
        .collection('marks');

/// Simpan reaksi di detik episode. Satu jejak per akun per 10 detik.
Future<void> addTrailMark(String episodeId, int second, String emoji) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null || episodeId.isEmpty || !kTrailEmojis.contains(emoji)) return;
  final name = (user.displayName?.trim().isNotEmpty ?? false)
      ? user.displayName!.trim()
      : 'Penonton';
  try {
    await _marks(episodeId).doc('${user.uid}_${second ~/ 10}').set({
      'uid': user.uid,
      'name': name.length > 60 ? name.substring(0, 60) : name,
      'emoji': emoji,
      'second': second,
      'at': FieldValue.serverTimestamp(),
    });
  } catch (e) {
    debugPrint('[trail] gagal menyimpan: $e');
  }
}

class _Mark {
  _Mark(this.uid, this.name, this.emoji, this.second);
  final String uid, name, emoji;
  final int second;
}

/// Lapisan di atas video: jejak reaksi muncul saat pemutaran sampai di
/// detiknya (bebas spoiler). Data dibaca per menit, maks 40 per menit.
class ReactionTrail extends StatefulWidget {
  const ReactionTrail({
    super.key,
    required this.episodeId,
    required this.controller,
    this.showPicker = false,
  });

  final String episodeId;
  final VideoPlayerController controller;
  final bool showPicker;

  @override
  State<ReactionTrail> createState() => _ReactionTrailState();
}

class _ReactionTrailState extends State<ReactionTrail> {
  final Map<int, List<_Mark>> _minutes = {};
  final List<_Mark> _visible = [];
  final List<Timer> _timers = [];
  int _last = -1;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onVideo);
  }

  @override
  void didUpdateWidget(ReactionTrail old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onVideo);
      widget.controller.addListener(_onVideo);
    }
    if (old.episodeId != widget.episodeId) {
      _minutes.clear();
      _visible.clear();
      _last = -1;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onVideo);
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  void _onVideo() {
    final v = widget.controller.value;
    if (!v.isInitialized || widget.episodeId.isEmpty) return;
    final now = v.position.inSeconds;
    if (now == _last) return;
    final from = _last;
    _last = now;
    final minute = now ~/ 60;
    if (!_minutes.containsKey(minute)) unawaited(_load(widget.episodeId, minute));
    // Lompatan (seek) tidak memunculkan jejak yang terlewati.
    if (!v.isPlaying || now < from || now - from > 2) return;
    final me = FirebaseAuth.instance.currentUser?.uid;
    for (final m in _minutes[minute] ?? const <_Mark>[]) {
      if (m.second > from && m.second <= now && m.uid != me) _show(m);
    }
  }

  Future<void> _load(String episodeId, int minute) async {
    _minutes[minute] = const [];
    try {
      final s = await _marks(episodeId)
          .where('second', isGreaterThanOrEqualTo: minute * 60)
          .where('second', isLessThan: (minute + 1) * 60)
          .limit(40)
          .get();
      if (!mounted || episodeId != widget.episodeId) return;
      _minutes[minute] = [
        for (final d in s.docs)
          _Mark(
            d.data()['uid'] as String? ?? '',
            d.data()['name'] as String? ?? '',
            d.data()['emoji'] as String? ?? '',
            (d.data()['second'] as num?)?.toInt() ?? 0,
          ),
      ];
    } catch (e) {
      debugPrint('[trail] gagal memuat: $e');
    }
  }

  void _show(_Mark m) {
    if (!mounted) return;
    setState(() {
      _visible.add(m);
      if (_visible.length > 3) _visible.removeAt(0);
    });
    _timers.removeWhere((t) => !t.isActive);
    _timers.add(Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _visible.remove(m));
    }));
  }

  void _send(String emoji) {
    final v = widget.controller.value;
    if (!v.isInitialized) return;
    final second = v.position.inSeconds;
    unawaited(addTrailMark(widget.episodeId, second, emoji));
    setState(() => _open = false);
    _show(_Mark('', 'Kamu', emoji, second));
  }

  Widget _chip(Widget child) => Container(
    margin: const EdgeInsets.only(top: 4),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: const Color(0x99000000),
      borderRadius: BorderRadius.circular(20),
    ),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: Colors.white,
      fontSize: 12,
      decoration: TextDecoration.none,
    );
    return Stack(
      children: [
        Positioned(
          left: 10,
          bottom: 64,
          child: IgnorePointer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final m in _visible)
                  _chip(Text('${m.emoji}  ${m.name}', style: style)),
              ],
            ),
          ),
        ),
        if (widget.showPicker)
          Positioned(
            right: 10,
            bottom: 64,
            child: _chip(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_open)
                    for (final e in kTrailEmojis)
                      GestureDetector(
                        onTap: () => _send(e),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(e, style: style.copyWith(fontSize: 20)),
                        ),
                      ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _open = !_open),
                    child: Icon(
                      _open ? Icons.close : Icons.add_reaction_outlined,
                      color: Colors.white,
                      size: 20,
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
