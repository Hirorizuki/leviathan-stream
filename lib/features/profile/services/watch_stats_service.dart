import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/data/home_cache_store.dart';
import '../../../core/models/user_profile_models.dart';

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
  static final _changes = StreamController<String>.broadcast();

  static bool markAnimeGenreSynced(String animeId, {required String uid}) {
    final cleanId = animeId.trim();
    if (uid.trim().isEmpty || cleanId.isEmpty) return false;
    return _syncedFirestoreAnimeIds.add((uid, cleanId));
  }

  static Future<Map<String, int>> readLocalGenreCounts(String uid) async {
    if (uid.trim().isEmpty) return const {};
    try {
      final prefs = await SharedPreferences.getInstance();
      return _readCounts(prefs, uid);
    } catch (_) {
      return const {};
    }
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
      _changes.add(uid);
    } catch (_) {
      _recordedSessionAnimeIds.remove(key);
    }
  }

  /// Local signals are only a fallback when there is no server aggregate.
  static String computeFavoriteGenre({
    Map<String, int> firestoreGenreCounts = const <String, int>{},
    String? firestoreFavoriteGenre,
    required Map<String, int> localGenreCounts,
    required List<SavedAnimeEntry> savedItems,
    required List<WatchHistoryEntry> historyItems,
    required List<WatchProgressEntry> continueItems,
  }) {
    final favorite = firestoreFavoriteGenre?.trim();
    if (favorite != null && favorite.isNotEmpty) return favorite;
    var highest = 0;
    String? top;
    for (final entry in firestoreGenreCounts.entries) {
      if (entry.value > highest && entry.key.trim().isNotEmpty) {
        highest = entry.value;
        top = entry.key.trim();
      }
    }
    if (top != null) return top;

    final tally = <String, int>{};
    localGenreCounts.forEach((genre, count) {
      if (genre.trim().isNotEmpty && count > 0) {
        tally[genre.trim()] = (tally[genre.trim()] ?? 0) + count * 2;
      }
    });

    final seenAnimeIds = <String>{
      for (final h in historyItems)
        if (h.animeId.trim().isNotEmpty) h.animeId.trim(),
      for (final c in continueItems)
        if (c.animeId.trim().isNotEmpty) c.animeId.trim(),
    };

    for (final animeId in seenAnimeIds) {
      final detail = HomeCacheStore.memoryAnimeDetail(animeId)?.data;
      if (detail != null) {
        for (final g in detail.genres) {
          final clean = g.trim();
          if (clean.isNotEmpty) tally[clean] = (tally[clean] ?? 0) + 2;
        }
      }
    }

    for (final item in savedItems) {
      for (final g in item.genres) {
        final clean = g.trim();
        if (clean.isNotEmpty) tally[clean] = (tally[clean] ?? 0) + 1;
      }
    }

    if (tally.isEmpty) return 'Belum ada';
    final sorted = tally.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.first.key;
  }
}

final localGenreCountsProvider = FutureProvider.autoDispose
    .family<Map<String, int>, String>((ref, uid) {
      final subscription = WatchStatsService._changes.stream.listen((changed) {
        if (changed == uid) ref.invalidateSelf();
      });
      ref.onDispose(subscription.cancel);
      return WatchStatsService.readLocalGenreCounts(uid);
    });
