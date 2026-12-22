import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

/// Penulisan statistik title. Semua bersifat best-effort dan divalidasi oleh rules.
class TitleService {
  static const minWatchSeconds = 180;
  static final _busy = <String>{};

  static FirebaseFirestore get _db => FirebaseFirestore.instance;
  static String? get _uid =>
      Firebase.apps.isEmpty ? null : FirebaseAuth.instance.currentUser?.uid;
  static DocumentReference<Map<String, dynamic>> _stats(String uid) =>
      _db.collection('user_stats').doc(uid);

  /// Satu hari aktif per tanggal (WIB).
  static Future<void> countDay() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      final d = (await _stats(uid).get()).data() ?? {};
      final last = (d['lastDayAt'] ?? d['lastAt']) as Timestamp?;
      DateTime wib(DateTime t) => t.toUtc().add(const Duration(hours: 7));
      final now = wib(DateTime.now());
      final then = last == null ? null : wib(last.toDate());
      if (then != null &&
          then.year == now.year &&
          then.month == now.month &&
          then.day == now.day) {
        return;
      }
      await _stats(uid).set({
        'days': FieldValue.increment(1),
        'lastDayAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  /// Dipanggil setelah pesan benar-benar tersimpan.
  static Future<void> countMessage(
      DocumentReference<Map<String, dynamic>> msg) async {
    final uid = _uid;
    if (uid == null) return;
    await countDay();
    try {
      await _stats(uid).set({
        'messages': FieldValue.increment(1),
        'lastAt': FieldValue.serverTimestamp(),
        'lastRoot': msg.parent.parent!.parent.id,
        'lastParent': msg.parent.parent!.id,
        'lastMsg': msg.id,
      }, SetOptions(merge: true));
    } catch (_) {
      // Ditolak bila kurang dari 10 detik sejak pesan terakhir.
    }
  }

  static Future<void> countEpisode({
    required String animeId,
    required int episode,
    required bool donghua,
    required bool seriesFinished,
    required List<int> allEpisodes,
  }) async {
    final uid = _uid;
    final id = animeId.replaceAll('/', '_').trim();
    if (uid == null || id.isEmpty) return;
    final key = '${id}_ep_$episode';
    if (!_busy.add('$uid/$key')) return;
    try {
      await countDay();
      final col = _db.collection('users').doc(uid).collection('watched_episodes');
      final kind = donghua ? 'donghua' : 'anime';

      Future<void> record(String docId, String field, String timeField) async {
        final ref = col.doc(docId);
        if ((await ref.get()).exists) return;
        final batch = _db.batch()
          ..set(ref, {
            'animeId': id,
            'episode': docId == key ? episode : 0,
            'kind': kind,
            'at': FieldValue.serverTimestamp(),
          })
          ..set(_stats(uid), {
            field: FieldValue.increment(1),
            'lastKey': docId,
            timeField: FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        await batch.commit();
      }

      await record(
          key, donghua ? 'donghuaEpisodes' : 'animeEpisodes', 'lastEpAt');

      if (seriesFinished && allEpisodes.isNotEmpty) {
        final seen = (await col.where('animeId', isEqualTo: id).get())
            .docs
            .map((d) => d.data()['episode'])
            .toSet();
        if (allEpisodes.every(seen.contains)) {
          await record('series_$id',
              donghua ? 'completedDonghua' : 'completedAnime', 'lastSeriesAt');
        }
      }
    } catch (_) {
      // Dicoba lagi pada penyimpanan progres berikutnya.
    } finally {
      _busy.remove('$uid/$key');
    }
  }
}
