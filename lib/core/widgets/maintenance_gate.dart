import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/player/providers/player_providers.dart';
import '../../features/profile/providers/profile_providers.dart';
import '../auth/auth_service.dart';

/// Menutup seluruh app saat maintenance, kecuali untuk admin dan super admin.
class MaintenanceGate extends ConsumerStatefulWidget {
  const MaintenanceGate({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<MaintenanceGate> createState() => _MaintenanceGateState();
}

class _MaintenanceGateState extends ConsumerState<MaintenanceGate> {
  StreamSubscription<Object?>? _config, _auth, _role;
  bool _on = false;
  bool _admin = false;
  String? _uid;

  @override
  void initState() {
    super.initState();
    if (Firebase.apps.isEmpty) return;
    final db = FirebaseFirestore.instance;
    _config = db.doc('app_config/maintenance').snapshots().listen((d) {
      _update(() => _on = d.data()?['enabled'] == true);
    }, onError: (_) {});
    _auth = ref.read(authServiceProvider).authStateChanges().listen((user) {
      _role?.cancel();
      _update(() {
        _uid = user?.uid;
        _admin = false;
      });
      if (user == null) return;
      // Semua yang login tercatat di users/, supaya muncul di daftar pendaftar.
      ref.read(userProfileRepositoryProvider).ensureUserDocument(user);
      _role = db.doc('user_roles/${user.uid}').snapshots().listen((d) {
        final role = d.data()?['role'];
        _update(() => _admin = role == 'admin' || role == 'super_admin');
      }, onError: (_) {});
    });
  }

  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    // Hentikan juga video mengambang.
    if (_on && !_admin) ref.read(floatingPipProvider.notifier).closePip();
  }

  Future<void> _login() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final auth = ref.read(authServiceProvider);
      if (_uid != null) await auth.signOut();
      await auth.signInWithGoogle();
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Login gagal')));
    }
  }

  @override
  void dispose() {
    _config?.cancel();
    _auth?.cancel();
    _role?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_on || _admin) return widget.child;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          const Expanded(
            child: Center(
              child: Text('⚠️ MAINTENANCE',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.w800)),
            ),
          ),
          TextButton(
            onPressed: _login,
            child: const Text('Masuk sebagai admin',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
          ),
        ]),
      ),
    );
  }
}
