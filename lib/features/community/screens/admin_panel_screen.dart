import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class AdminPanelScreen extends StatefulWidget {
  const AdminPanelScreen({super.key, required this.isSuperAdmin, required this.canCategories});
  final bool isSuperAdmin;
  final bool canCategories;

  @override
  State<AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends State<AdminPanelScreen> {
  static const _perms = [
    'delete_message', 'pin_message', 'manage_reports', 'manage_categories',
    'manage_chat', 'mute_user', 'suspend_user', 'ban_user',
  ];
  final _db = FirebaseFirestore.instance;
  final _category = TextEditingController();
  final _username = TextEditingController();
  final _selected = <String>{};
  bool _adminOnly = false;
  late final _stats = Future.wait([
    _db.collection('users').count().get(),
    _db.collection('community_channels').count().get(),
    _db.collection('community_reports').where('status', isEqualTo: 'pending').count().get(),
  ]);

  @override
  void dispose() {
    _category.dispose();
    _username.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    var result = 'Tersimpan';
    try {
      await action();
    } catch (e) {
      result = 'Gagal: $e';
    }
    messenger.showSnackBar(SnackBar(content: Text(result)));
  }

  void _audit(WriteBatch batch, String action, String target) {
    final user = FirebaseAuth.instance.currentUser!;
    batch.set(_db.collection('admin_audit_logs').doc(), {
      'actorId': user.uid,
      'actorUsername': (user.email ?? 'admin').split('@').first,
      'action': action,
      'targetId': target,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _addCategory() async {
    final name = _category.text.trim();
    final slug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    if (slug.replaceAll('-', '').isEmpty) throw 'Nama tidak valid';
    final ref = _db.collection('community_channels').doc('$slug-${DateTime.now().millisecondsSinceEpoch}');
    final batch = _db.batch()
      ..set(ref, {
        'name': name,
        'slug': slug,
        'description': '',
        'type': 'custom',
        'writeRole': _adminOnly ? 'admin' : 'all',
        'order': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'isLocked': false,
      });
    _audit(batch, 'create_category', slug);
    await batch.commit();
    _category.clear();
  }

  Future<void> _setRole(bool makeAdmin) async {
    final name = _username.text.trim().toLowerCase().replaceAll('@', '');
    if (name.isEmpty) throw 'Isi username';
    final uid = (await _db.collection('usernames').doc(name).get()).data()?['uid'] as String?;
    if (uid == null) throw 'Username tidak ditemukan';
    final ref = _db.collection('user_roles').doc(uid);
    if ((await ref.get()).data()?['role'] == 'super_admin') throw 'Super Admin tidak bisa diubah';
    final batch = _db.batch()
      ..set(ref, {
        'role': makeAdmin ? 'admin' : 'user',
        'permissions': makeAdmin ? _selected.toList() : <String>[],
      });
    _audit(batch, makeAdmin ? 'grant_admin' : 'revoke_admin', uid);
    await batch.commit();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Panel Admin')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FutureBuilder(
          future: _stats,
          builder: (_, snap) => Text(snap.hasError
              ? 'Statistik gagal: ${snap.error}'
              : !snap.hasData
                  ? 'Memuat statistik...'
                  : 'Pengguna: ${snap.data![0].count}\nKategori: ${snap.data![1].count}\nLaporan pending: ${snap.data![2].count}'),
        ),
        if (widget.canCategories) ...[
          const Divider(height: 32),
          TextField(controller: _category, decoration: const InputDecoration(labelText: 'Nama kategori baru')),
          SwitchListTile(
            title: const Text('Khusus admin'),
            subtitle: Text(_adminOnly
                ? 'Hanya admin bisa kirim pesan; lainnya baca dan react'
                : 'Semua pengguna bisa kirim pesan'),
            value: _adminOnly,
            onChanged: (v) => setState(() => _adminOnly = v),
          ),
          FilledButton(onPressed: () => _run(_addCategory), child: const Text('Tambah kategori')),
        ],
        if (widget.isSuperAdmin) ...[
          const Divider(height: 32),
          TextField(controller: _username, decoration: const InputDecoration(labelText: 'Username')),
          Wrap(spacing: 6, children: [
            for (final p in _perms)
              FilterChip(
                label: Text(p),
                selected: _selected.contains(p),
                onSelected: (on) => setState(() => on ? _selected.add(p) : _selected.remove(p)),
              ),
          ]),
          FilledButton(onPressed: () => _run(() => _setRole(true)), child: const Text('Jadikan admin')),
          TextButton(onPressed: () => _run(() => _setRole(false)), child: const Text('Cabut admin')),
        ],
      ]),
    );
  }
}
