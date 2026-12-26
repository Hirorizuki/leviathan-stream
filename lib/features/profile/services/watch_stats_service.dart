import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Unconfirmed increments live only for this process. Do not retry inside a
/// failed Firestore call; the next progress checkpoint can retry the same UID.
class WatchMinuteBuffer {
  final _pending = <String, int>{};
  final _writing = <String>{};

  Future<void> flush(
    String uid,
    int minutes,
    Future<void> Function(int) send,
  ) async {
    if (uid.isEmpty) return;
    if (minutes > 0) _pending[uid] = (_pending[uid] ?? 0) + minutes;
    if (!_pending.containsKey(uid) || !_writing.add(uid)) return;
    try {
      while (_pending.containsKey(uid)) {
        final batch = _pending[uid]!.clamp(1, 1440);
        try {
          await send(batch);
        } on Exception {
          return;
        } on StateError {
          return;
        }
        final remaining = _pending[uid]! - batch;
        if (remaining == 0) {
          _pending.remove(uid);
        } else {
          _pending[uid] = remaining;
        }
      }
    } finally {
      _writing.remove(uid);
    }
  }
}

/// Persists lightweight local genre watch counts (100% on-device, zero API calls).
class WatchStatsService {
  WatchStatsService._();

  static final completedMinutes = WatchMinuteBuffer();

  // The legacy device-wide key has no reliable owner and cannot be migrated.
  static String _countsKey(String uid) => 'leviathan_genre_watch_counts_v2:$uid';
  static final _recordedSessionAnimeIds = <(String, String)>{};
  static final _syncedFirestoreAnimeIds = <(String, String)>{};

  static bool markAnimeGenreSynced(String animeId, {required String uid}) {
    final cleanId = animeId.trim();
    if (uid.trim().isEmpty || cleanId.isEmpty) return false;
    return _syncedFirestoreAnimeIds.add((uid, cleanId));
  }

  static Map<String, int> _readCounts(SharedPreferences prefs, String uid) {
    try {
      final raw = prefs.getString(_countsKey(uid));
      if (raw == null || raw.trim().isEmpty) return const <String, int>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const <String, int>{};
      final out = <String, int>{};
      decoded.forEach((key, value) {
        final k = key.toString().trim();
        final v = (value is num) ? value.toInt() : 0;
        if (k.isNotEmpty && v > 0) out[k] = v;
      });
      return out;
    } catch (_) {
      return const <String, int>{};
    }
  }

  static Future<void> recordWatchedGenres(
    String animeId,
    Iterable<String> genres, {
    required String uid,
  }) async {
    final cleanId = animeId.trim();
    if (uid.trim().isEmpty || cleanId.isEmpty) return;
    final cleanGenres = genres
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty && g.length <= 40)
        .toList(growable: false);
    final key = (uid, cleanId);
    if (cleanGenres.isEmpty || !_recordedSessionAnimeIds.add(key)) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      // Keep read/modify/set synchronous against the shared in-memory cache.
      final counts = Map<String, int>.from(_readCounts(prefs, uid));
      for (final genre in cleanGenres) {
        counts[genre] = (counts[genre] ?? 0) + 1;
      }
      await prefs.setString(_countsKey(uid), jsonEncode(counts));
    } catch (_) {
      _recordedSessionAnimeIds.remove(key);
    }
  }
}
