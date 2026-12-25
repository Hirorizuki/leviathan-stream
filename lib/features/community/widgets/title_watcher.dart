import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import '../../../core/services/system_notification_service.dart';
import '../data/title_service.dart';
import 'titles.dart';

/// Membuka title yang syaratnya terpenuhi, lalu memberi notifikasi.
class TitleWatcher extends StatefulWidget {
  const TitleWatcher({super.key});

  @override
  State<TitleWatcher> createState() => _TitleWatcherState();
}

class _TitleWatcherState extends State<TitleWatcher>
    with WidgetsBindingObserver {
  StreamSubscription<User?>? _auth;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sub;
  bool _claiming = false;
  final _tried = <String>{}; // cegah ulang tanpa henti bila ditolak rules

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Firebase.apps.isEmpty) return;
    _auth = FirebaseAuth.instance.authStateChanges().listen((user) {
      _sub?.cancel();
      _sub = null;
      if (user == null) return;
      TitleService.countDay();
      _sub = FirebaseFirestore.instance
          .collection('user_stats')
          .doc(user.uid)
          .snapshots()
          .listen((d) => _claim(user.uid, d.data() ?? {}), onError: (_) {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) TitleService.countDay();
  }

  Future<void> _claim(String uid, Map<String, dynamic> stats) async {
    if (_claiming) return;
    _claiming = true;
    final db = FirebaseFirestore.instance;
    final unlocked = List<String>.from(stats['unlocked'] ?? const []);
    final equipped = List<String>.from(stats['equipped'] ?? const []);
    // Satu title per penulisan, sesuai rules.
    for (final t in titles) {
      if (unlocked.contains(t.id) || !t.eligible(stats, equipped)) continue;
      if (!_tried.add('$uid/${t.id}')) continue;
      try {
        final batch = db.batch()
          ..set(
              db.collection('user_stats').doc(uid),
              {
                'unlocked': FieldValue.arrayUnion([t.id])
              },
              SetOptions(merge: true))
          ..set(
              db
                  .collection('user_notifications')
                  .doc(uid)
                  .collection('items')
                  .doc('title_${t.id}'),
              {
                'senderId': uid,
                'senderName': 'Leviathan',
                'type': 'title',
                'text': 'Kamu mendapatkan title ${t.name}',
                'createdAt': FieldValue.serverTimestamp(),
              });
        // Tanpa await: saat offline, commit menunggu server.
        unawaited(batch.commit().then((_) => _notify(uid, t)).catchError((_) {}));
      } catch (_) {}
    }
    _claiming = false;
  }

  void _notify(String uid, TitleDef t) {
    SystemNotificationService.showNotification(
      stableKey: 'title_${uid}_${t.id}',
      title: 'Title baru terbuka!',
      body: 'Kamu mendapatkan title ${t.name}',
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Title baru terbuka: ${t.name}')));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _auth?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
