import 'dart:async';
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
      speed = (d['speed'] as num?)?.toDouble() ?? 1,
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
  final double position, speed;
  final DateTime? updatedAt, hostSeen;

  /// Host dianggap aktif bila heartbeat terakhir kurang dari 90 detik.
  bool aliveAt(DateTime now) =>
      hostSeen == null || now.difference(hostSeen!).inSeconds < 90;
}

/// Satu event real-time dari `watch_rooms/{code}/events`.
/// type: play | pause | seek | speed | reaction | typing | host
class NobarEvent {
  NobarEvent(this.id, Map<String, dynamic> d)
    : type = d['type'] as String? ?? '',
      uid = d['uid'] as String? ?? '',
      name = d['name'] as String? ?? '',
      at = (d['at'] as Timestamp?)?.toDate(),
      position = (d['position'] as num?)?.toDouble() ?? 0,
      speed = (d['speed'] as num?)?.toDouble() ?? 1,
      value = d['value'] as String? ?? '';

  final String id, type, uid, name, value;
  final DateTime? at;
  final double position, speed;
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

  /// Event baru sejak sekarang (dengan jeda 5 detik untuk menutup celah
  /// saat koneksi baru dibuka). Event lama tidak diputar ulang.
  Stream<NobarEvent> watchEvents(String code) {
    final since = DateTime.now().subtract(const Duration(seconds: 5));
    return _rooms
        .doc(code)
        .collection('events')
        .where('at', isGreaterThan: Timestamp.fromDate(since))
        .snapshots()
        .expand(
          (s) => s.docChanges
              .where((c) => c.type == DocumentChangeType.added)
              .map((c) => NobarEvent(c.doc.id, c.doc.data() ?? {})),
        );
  }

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
        'speed': 1,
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

  /// Kirim event ke semua peserta. Event disimpan 1 hari (TTL `expireAt`).
  Future<void> sendEvent(
    String code,
    String type, {
    double position = 0,
    double speed = 1,
    String value = '',
  }) =>
      _rooms.doc(code).collection('events').add({
        'type': type,
        'uid': user.uid,
        'name': userName,
        'at': FieldValue.serverTimestamp(),
        'position': position,
        'speed': speed,
        'value': value,
        'expireAt': Timestamp.fromDate(
          DateTime.now().add(const Duration(days: 1)),
        ),
      });

  /// Status peserta: `synced` atau `buffering`, plus latensi terakhir.
  Future<void> setStatus(
    String code,
    String status, {
    int? latencyMs,
  }) => _rooms.doc(code).collection('members').doc(user.uid).set(
    {'status': status, if (latencyMs != null) 'latencyMs': latencyMs},
    SetOptions(merge: true),
  );

  /// Host menyerahkan peran ke anggota lain. Anggota harus sudah ada
  /// di `members` (pernah tercatat ping).
  Future<void> transferHost(String code, String newHostId, String newName) async {
    await _rooms.doc(code).update({
      'hostId': newHostId,
      'hostName': newName,
    });
    await sendEvent(code, 'host', value: newHostId);
  }

  /// Menulis kehadiran, lalu mengembalikan selisih jam server terhadap HP.
  int? latencyMs;

  Future<Duration?> ping(String code) async {
    final ref = _rooms.doc(code).collection('members').doc(user.uid);
    final t0 = DateTime.now();
    await ref.set({'name': userName, 'lastSeen': FieldValue.serverTimestamp()}, SetOptions(merge: true));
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

  /// Host menutup room: hapus chat, event, anggota, lalu room.
  Future<void> close(String code) async {
    final room = _rooms.doc(code);
    for (final sub in ['messages', 'members', 'events']) {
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
