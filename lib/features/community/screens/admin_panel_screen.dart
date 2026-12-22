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

  late final _maintenance = _db.doc('app_config/maintenance').snapshots();
  late final _users = _db.collection('users').snapshots();

  Future<void> _setMaintenance(bool on) async {
    if (on) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Nyalakan maintenance?'),
          content: const Text('Semua pengguna selain admin tidak bisa memakai app.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Nyalakan')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _run(() async {
      final batch = _db.batch()
        ..set(_db.doc('app_config/maintenance'), {
          'enabled': on,
          'updatedBy': FirebaseAuth.instance.currentUser!.uid,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      _audit(batch, on ? 'maintenance_on' : 'maintenance_off', 'app');
      await batch.commit();
    });
  }

  Widget _userList() => StreamBuilder(
        stream: _users,
        builder: (_, snap) {
          if (snap.hasError) return Text('Daftar gagal dimuat: ${snap.error}');
          if (!snap.hasData) return const Text('Memuat pendaftar...');
          final docs = [...snap.data!.docs];
          int time(Object? t) => t is Timestamp ? t.millisecondsSinceEpoch : 0;
          docs.sort((a, b) => time(b.data()['createdAt']) - time(a.data()['createdAt']));
          String text(Object? v, String empty) => v is String && v.isNotEmpty ? v : empty;
          return ExpansionTile(
            title: Text('Total pendaftar: ${docs.length}'),
            children: [
              for (final d in docs)
                ListTile(
                  dense: true,
                  title: Text(text(d.data()['displayName'], 'Tanpa nama')),
                  subtitle: SelectableText(
                      '${text(d.data()['email'], 'Tanpa email')}\n'
                      '${d.data()['username'] == null ? 'Belum punya username' : '@${d.data()['username']}'}'),
                ),
            ],
          );
        },
      );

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
        const Divider(height: 32),
        StreamBuilder(
          stream: _maintenance,
          builder: (_, snap) => SwitchListTile(
            title: const Text('Maintenance'),
            subtitle: Text(snap.data?.data()?['enabled'] == true
                ? 'ON: hanya admin yang bisa masuk'
                : 'OFF'),
            value: snap.data?.data()?['enabled'] == true,
            onChanged: snap.hasData ? _setMaintenance : null,
          ),
        ),
        _userList(),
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
