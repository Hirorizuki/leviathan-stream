import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Data satu room nobar (`watch_rooms/{code}`).
class NobarRoom {
  NobarRoom(this.code, Map<String, dynamic> d)
    : hostId = d['hostId'] as String? ?? '',
      hostName = d['hostName'] as String? ?? '',
      name = d['name'] as String? ?? '',
      isPublic = d['isPublic'] == true,
      allowControl = d['allowControl'] == true,
      buffering = d['buffering'] == true,
      animeId = d['animeId'] as String? ?? '',
      title = d['title'] as String? ?? '',
      posterUrl = d['posterUrl'] as String? ?? '',
      episode = (d['episode'] as num?)?.toInt() ?? 1,
      episodeId = d['episodeId'] as String? ?? '',
      updatedBy = d['updatedBy'] as String? ?? '',
      playing = d['playing'] == true,
      position = (d['position'] as num?)?.toDouble() ?? 0,
      viewers = (d['viewers'] as num?)?.toInt() ?? 1,
      updatedAt = (d['updatedAt'] as Timestamp?)?.toDate(),
      hostSeen = (d['hostSeen'] as Timestamp?)?.toDate();

  final String code,
      hostId,
      hostName,
      name,
      animeId,
      title,
      posterUrl,
      episodeId,
      updatedBy;
  final bool isPublic, allowControl, playing, buffering;
  final int episode, viewers;
  final double position;
  final DateTime? updatedAt, hostSeen;

  /// Host dianggap aktif bila heartbeat terakhir kurang dari 90 detik.
  bool aliveAt(DateTime now) =>
      hostSeen == null || now.difference(hostSeen!).inSeconds < 90;
}

class NobarRepository {
  NobarRepository._();
  static final instance = NobarRepository._();

  final _db = FirebaseFirestore.instance;
  CollectionReference<Map<String, dynamic>> get _rooms =>
      _db.collection('watch_rooms');

  User get user => FirebaseAuth.instance.currentUser!;
  String get userName {
    final n = user.displayName?.trim() ?? '';
    return n.isNotEmpty ? n : (user.email ?? 'Penonton').split('@').first;
  }

  /// Semua room publik yang host-nya aktif. Tidak ada batas jumlah.
  Stream<List<NobarRoom>> watchPublic() => _rooms
      .where('isPublic', isEqualTo: true)
      .snapshots()
      .map((s) => s.docs.map((d) => NobarRoom(d.id, d.data())).toList());

  Stream<NobarRoom?> watchRoom(String code) => _rooms
      .doc(code)
      .snapshots()
      .map((d) => d.exists ? NobarRoom(d.id, d.data()!) : null);

  Future<NobarRoom?> find(String code) async {
    final d = await _rooms
        .doc(code)
        .get(const GetOptions(source: Source.server));
    return d.exists ? NobarRoom(d.id, d.data()!) : null;
  }

  Future<String> create({
    required String name,
    required bool isPublic,
    required bool allowControl,
    required String animeId,
    required String title,
    required String posterUrl,
    required int episode,
    required String episodeId,
  }) async {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    for (var attempt = 0; attempt < 5; attempt++) {
      final code = List.generate(
        6,
        (_) => chars[rnd.nextInt(chars.length)],
      ).join();
      if (await find(code) != null) continue;
      await _rooms.doc(code).set({
        'hostId': user.uid,
        'hostName': userName,
        'name': name.trim().isEmpty ? 'Nobar $userName' : name.trim(),
        'isPublic': isPublic,
        'allowControl': allowControl,
        'animeId': animeId,
        'title': title,
        'posterUrl': posterUrl,
        'episode': episode,
        'episodeId': episodeId,
        'playing': false,
        'position': 0,
        'viewers': 1,
        'updatedBy': user.uid,
        'updatedAt': FieldValue.serverTimestamp(),
        'hostSeen': FieldValue.serverTimestamp(),
      });
      return code;
    }
    throw StateError('Gagal membuat kode room, coba lagi.');
  }

  Future<void> update(String code, Map<String, dynamic> data) =>
      _rooms.doc(code).update(data);

  /// Menulis kehadiran, lalu mengembalikan selisih jam server terhadap HP.
  /// Lama bolak-balik tulis ke server pada ping terakhir.
  int? latencyMs;

  Future<Duration?> ping(String code) async {
    final ref = _rooms.doc(code).collection('members').doc(user.uid);
    final t0 = DateTime.now();
    await ref.set({'name': userName, 'lastSeen': FieldValue.serverTimestamp()});
    final t1 = DateTime.now();
    latencyMs = t1.difference(t0).inMilliseconds;
    final snap = await ref.get(const GetOptions(source: Source.server));
    final server = (snap.data()?['lastSeen'] as Timestamp?)?.toDate();
    return server?.difference(t0.add(t1.difference(t0) ~/ 2));
  }

  Future<int> activeMembers(String code, DateTime now) async {
    final s = await _rooms.doc(code).collection('members').get();
    return s.docs.where((d) {
      final seen = (d.data()['lastSeen'] as Timestamp?)?.toDate();
      return seen != null && now.difference(seen).inSeconds < 75;
    }).length;
  }

  Future<void> leave(String code) =>
      _rooms.doc(code).collection('members').doc(user.uid).delete();

  /// Host menutup room: hapus chat, anggota, lalu room.
  Future<void> close(String code) async {
    final room = _rooms.doc(code);
    for (final sub in ['messages', 'members']) {
      while (true) {
        final s = await room.collection(sub).limit(400).get();
        if (s.docs.isEmpty) break;
        final batch = _db.batch();
        for (final d in s.docs) {
          batch.delete(d.reference);
        }
        await batch.commit();
        if (s.docs.length < 400) break;
      }
    }
    await room.delete();
  }

  Stream<List<Map<String, dynamic>>> watchMembers(String code) => _rooms
      .doc(code)
      .collection('members')
      .snapshots()
      .map((s) => s.docs.map((d) => {...d.data(), 'uid': d.id}).toList());

  Stream<List<Map<String, dynamic>>> watchChat(String code) => _rooms
      .doc(code)
      .collection('messages')
      .orderBy('createdAt', descending: true)
      .limit(60)
      .snapshots()
      .map((s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList());

  Future<void> send(String code, String text) =>
      _rooms.doc(code).collection('messages').add({
        'uid': user.uid,
        'name': userName,
        'text': text,
        'createdAt': FieldValue.serverTimestamp(),
      });
}
