import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../models/anime_models.dart';
import '../models/user_profile_models.dart';

typedef FirebaseIdTokenProvider = Future<String?> Function({bool forceRefresh});

/// Lightweight PostgREST client for high-frequency user watch data
/// (`saved_anime`, `watch_progress`, `watch_history`) stored in Supabase
/// Postgres and authenticated with Firebase Auth ID Tokens (Supabase
/// Third-Party Auth).
///
/// Strict No-Image Policy:
/// - Never uploads images or uses Supabase Storage.
/// - `poster_url` and `banner_url` are strictly validated to be short HTTPS
///   URLs (`<= 512` chars, no whitespace, no `data:`/base64).
class SupabaseWatchStore {
  SupabaseWatchStore({
    required String baseUrl,
    required String anonKey,
    Dio? dio,
    FirebaseIdTokenProvider? tokenProvider,
  })  : _baseUrl = _normalizeHttpsBaseUrl(baseUrl),
        _anonKey = anonKey.trim(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
                validateStatus: (status) => status != null && status < 600,
              ),
            ),
        _tokenProvider = tokenProvider ?? _defaultFirebaseTokenProvider;

  static const String _envUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  static const int maxSavedAnimeItems = 100;
  static const int maxContinueWatchingItems = 10;
  static const int maxWatchHistoryItems = 60;
  static const int maxPosterUrlLength = 512;

  final String _baseUrl;
  final String _anonKey;
  final Dio _dio;
  final FirebaseIdTokenProvider _tokenProvider;

  final Map<String, List<SavedAnimeEntry>> _savedCache =
      <String, List<SavedAnimeEntry>>{};
  final Map<String, StreamController<List<SavedAnimeEntry>>> _savedControllers =
      <String, StreamController<List<SavedAnimeEntry>>>{};

  final Map<String, List<WatchProgressEntry>> _progressCache =
      <String, List<WatchProgressEntry>>{};
  final Map<String, StreamController<List<WatchProgressEntry>>>
      _progressControllers =
      <String, StreamController<List<WatchProgressEntry>>>{};

  final Map<String, List<WatchHistoryEntry>> _historyCache =
      <String, List<WatchHistoryEntry>>{};
  final Map<String, StreamController<List<WatchHistoryEntry>>>
      _historyControllers =
      <String, StreamController<List<WatchHistoryEntry>>>{};

  bool get isConfigured => _baseUrl.isNotEmpty && _anonKey.isNotEmpty;

  /// Creates a store from `--dart-define=SUPABASE_URL=...` and
  /// `--dart-define=SUPABASE_ANON_KEY=...`, or returns `null` if unconfigured.
  static SupabaseWatchStore? fromEnvironment() {
    final store = SupabaseWatchStore(
      baseUrl: _envUrl,
      anonKey: _envAnonKey,
    );
    return store.isConfigured ? store : null;
  }

  static String _normalizeHttpsBaseUrl(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty || !trimmed.startsWith('https://')) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return '';
    return trimmed;
  }

  static Future<String?> _defaultFirebaseTokenProvider({
    bool forceRefresh = false,
  }) async {
    if (Firebase.apps.isEmpty) return null;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    return user.getIdToken(forceRefresh);
  }

  /// Strict URL sanitizer matching Postgres `CHECK` constraints:
  /// only HTTPS URLs `<= 512` chars with zero whitespace (blocks `data:image`,
  /// base64 blobs, `http://`, and local paths).
  static String? sanitizeHttpsUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.length > maxPosterUrlLength) return null;
    if (trimmed.contains(RegExp(r'\s'))) return null;
    if (!trimmed.startsWith('https://')) return null;
    return trimmed;
  }

  static String _clampRequiredText(String? raw, int maxLen, String fallback) {
    final trimmed = raw?.trim() ?? '';
    final effective = trimmed.isEmpty ? fallback : trimmed;
    return effective.length > maxLen
        ? effective.substring(0, maxLen)
        : effective;
  }

  static String? _clampNullableText(String? raw, int maxLen) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed.length > maxLen ? trimmed.substring(0, maxLen) : trimmed;
  }

  static List<String> _sanitizeGenres(Iterable<String> raw) {
    final out = <String>[];
    for (final entry in raw) {
      final clean = entry.trim();
      if (clean.isEmpty) continue;
      out.add(clean.length > 64 ? clean.substring(0, 64) : clean);
      if (out.length >= 20) break;
    }
    return out;
  }

  Future<Response<dynamic>?> _request(
    String method,
    String path, {
    Map<String, dynamic>? queryParameters,
    Object? data,
    Map<String, String>? extraHeaders,
  }) async {
    if (!isConfigured) return null;
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = await _tokenProvider(forceRefresh: attempt == 1);
      if (token == null || token.trim().isEmpty) return null;
      final headers = <String, String>{
        'apikey': _anonKey,
        'Authorization': 'Bearer ${token.trim()}',
        'Accept': 'application/json',
        if (data != null) 'Content-Type': 'application/json',
        ...?extraHeaders,
      };
      final response = await _dio.request<dynamic>(
        '$_baseUrl/rest/v1/$path',
        data: data,
        queryParameters: queryParameters,
        options: Options(method: method, headers: headers),
      );
      if (response.statusCode == 401 && attempt == 0) {
        continue;
      }
      return response;
    }
    return null;
  }

  bool _isOk(Response<dynamic>? res) =>
      res != null &&
      res.statusCode != null &&
      res.statusCode! >= 200 &&
      res.statusCode! < 300;

  // ---------------------------------------------------------------------------
  // Saved Anime (`public.saved_anime`)
  // ---------------------------------------------------------------------------

  StreamController<List<SavedAnimeEntry>> _savedControllerFor(String uid) =>
      _savedControllers.putIfAbsent(
        uid,
        () => StreamController<List<SavedAnimeEntry>>.broadcast(),
      );

  void _emitSaved(String uid, List<SavedAnimeEntry> items) {
    final sorted = List<SavedAnimeEntry>.from(items)
      ..sort((a, b) => b.savedAt.compareTo(a.savedAt));
    final bounded = sorted.take(maxSavedAnimeItems).toList(growable: false);
    _savedCache[uid] = bounded;
    final ctrl = _savedControllers[uid];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(bounded);
    }
  }

  Future<List<SavedAnimeEntry>> refreshSavedAnime(String uid) async {
    final res = await _request(
      'GET',
      'saved_anime',
      queryParameters: <String, dynamic>{
        'select':
            'anime_id,title,poster_url,type,status,rating,genres,views,current_episode,saved_at',
        'user_id': 'eq.$uid',
        'order': 'saved_at.desc',
        'limit': '$maxSavedAnimeItems',
      },
    );
    if (!_isOk(res) || res!.data is! List) {
      return _savedCache[uid] ?? const <SavedAnimeEntry>[];
    }
    final list = (res.data as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .map(SavedAnimeEntry.fromSupabaseJson)
        .where((e) => e.id.isNotEmpty)
        .toList(growable: false);
    _emitSaved(uid, list);
    return list;
  }

  Stream<List<SavedAnimeEntry>> watchSavedAnime(String uid) {
    final ctrl = _savedControllerFor(uid);
    return Stream<List<SavedAnimeEntry>>.multi((sink) {
      final cached = _savedCache[uid];
      if (cached != null) {
        sink.add(cached);
      }
      final sub = ctrl.stream.listen(
        sink.add,
        onError: (_) {},
      );
      unawaited(
        refreshSavedAnime(uid).then((list) {
          if (cached == null && !sink.isClosed) {
            sink.add(list);
          }
        }).catchError((Object _) {}),
      );
      sink.onCancel = sub.cancel;
    });
  }

  Future<bool> toggleSavedAnime(
    String uid,
    AnimeItem item, {
    required String docId,
  }) async {
    if (docId.isEmpty) return false;
    final existing = _savedCache[uid] ?? await refreshSavedAnime(uid);
    final alreadySaved = existing.any((e) => e.id == docId);
    if (alreadySaved) {
      await removeSavedAnime(uid, docId);
      return false;
    }

    final now = DateTime.now().toUtc();
    final safePoster = sanitizeHttpsUrl(item.posterUrl);
    final entry = SavedAnimeEntry(
      id: docId,
      title: _clampRequiredText(item.title, 300, 'Tanpa Judul'),
      posterUrl: safePoster,
      type: _clampRequiredText(item.type, 50, 'TV'),
      status: _clampRequiredText(item.status, 50, 'Ongoing'),
      rating: _clampNullableText(item.rating, 20),
      genres: _sanitizeGenres(item.genres),
      views: item.views.clamp(0, 2000000000),
      currentEpisode: item.currentEpisode?.clamp(0, 100000),
      savedAt: now.toLocal(),
    );

    final res = await _request(
      'POST',
      'saved_anime',
      queryParameters: const <String, dynamic>{'on_conflict': 'user_id,anime_id'},
      extraHeaders: const <String, String>{
        'Prefer': 'resolution=merge-duplicates,return=minimal',
      },
      data: <String, dynamic>{
        'user_id': uid,
        'anime_id': entry.id,
        'title': entry.title,
        'poster_url': entry.posterUrl,
        'type': entry.type,
        'status': entry.status,
        'rating': entry.rating,
        'genres': entry.genres,
        'views': entry.views,
        'current_episode': entry.currentEpisode,
        'saved_at': now.toIso8601String(),
      },
    );
    if (!_isOk(res)) {
      throw StateError('Supabase saved_anime upsert failed (${res?.statusCode})');
    }

    final next = <SavedAnimeEntry>[
      entry,
      ...existing.where((e) => e.id != docId),
    ];
    _emitSaved(uid, next);
    return true;
  }

  Future<void> removeSavedAnime(String uid, String docId) async {
    if (docId.isEmpty) return;
    final res = await _request(
      'DELETE',
      'saved_anime',
      queryParameters: <String, dynamic>{
        'user_id': 'eq.$uid',
        'anime_id': 'eq.$docId',
      },
    );
    if (!_isOk(res)) {
      throw StateError('Supabase saved_anime delete failed (${res?.statusCode})');
    }
    final existing = _savedCache[uid];
    if (existing != null) {
      _emitSaved(
        uid,
        existing.where((e) => e.id != docId).toList(growable: false),
      );
    }
  }

  Future<void> clearSavedAnime(String uid) async {
    final res = await _request(
      'DELETE',
      'saved_anime',
      queryParameters: <String, dynamic>{'user_id': 'eq.$uid'},
    );
    if (!_isOk(res)) {
      throw StateError('Supabase saved_anime clear failed (${res?.statusCode})');
    }
    _emitSaved(uid, const <SavedAnimeEntry>[]);
  }

  // ---------------------------------------------------------------------------
  // Watch Progress (`public.watch_progress`)
  // ---------------------------------------------------------------------------

  StreamController<List<WatchProgressEntry>> _progressControllerFor(
    String uid,
  ) =>
      _progressControllers.putIfAbsent(
        uid,
        () => StreamController<List<WatchProgressEntry>>.broadcast(),
      );

  void _emitProgress(String uid, List<WatchProgressEntry> items) {
    final sorted = List<WatchProgressEntry>.from(items)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final bounded =
        sorted.take(maxContinueWatchingItems).toList(growable: false);
    _progressCache[uid] = bounded;
    final ctrl = _progressControllers[uid];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(bounded);
    }
  }

  Future<List<WatchProgressEntry>> refreshContinueWatching(String uid) async {
    final res = await _request(
      'GET',
      'watch_progress',
      queryParameters: <String, dynamic>{
        'select':
            'anime_id,title,poster_url,banner_url,episode_number,episode_label,position_seconds,duration_seconds,updated_at',
        'user_id': 'eq.$uid',
        'order': 'updated_at.desc',
        'limit': '$maxContinueWatchingItems',
      },
    );
    if (!_isOk(res) || res!.data is! List) {
      return _progressCache[uid] ?? const <WatchProgressEntry>[];
    }
    final list = (res.data as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .map(WatchProgressEntry.fromSupabaseJson)
        .where((e) => e.animeId.isNotEmpty)
        .toList(growable: false);
    _emitProgress(uid, list);
    return list;
  }

  Stream<List<WatchProgressEntry>> watchContinueWatching(String uid) {
    final ctrl = _progressControllerFor(uid);
    return Stream<List<WatchProgressEntry>>.multi((sink) {
      final cached = _progressCache[uid];
      if (cached != null) {
        sink.add(cached);
      }
      final sub = ctrl.stream.listen(
        sink.add,
        onError: (_) {},
      );
      unawaited(
        refreshContinueWatching(uid).then((list) {
          if (cached == null && !sink.isClosed) {
            sink.add(list);
          }
        }).catchError((Object _) {}),
      );
      sink.onCancel = sub.cancel;
    });
  }

  Future<void> saveWatchProgress({
    required String uid,
    required String docId,
    required WatchProgressEntry entry,
  }) async {
    if (docId.isEmpty) return;
    final now = DateTime.now().toUtc();
    final safeDuration = entry.durationSeconds.clamp(1, 86400);
    final safePosition = entry.positionSeconds.clamp(0, safeDuration);
    final safeEp = entry.episodeNumber.clamp(0, 100000);
    final normalized = WatchProgressEntry(
      animeId: docId,
      title: _clampRequiredText(entry.title, 300, 'Tanpa Judul'),
      posterUrl: sanitizeHttpsUrl(entry.posterUrl),
      bannerUrl: sanitizeHttpsUrl(entry.bannerUrl),
      episodeNumber: safeEp,
      episodeLabel: _clampRequiredText(
        entry.episodeLabel,
        100,
        safeEp > 0 ? 'EP $safeEp' : 'Movie',
      ),
      positionSeconds: safePosition,
      durationSeconds: safeDuration,
      updatedAt: now.toLocal(),
    );

    final res = await _request(
      'POST',
      'watch_progress',
      queryParameters: const <String, dynamic>{'on_conflict': 'user_id,anime_id'},
      extraHeaders: const <String, String>{
        'Prefer': 'resolution=merge-duplicates,return=minimal',
      },
      data: <String, dynamic>{
        'user_id': uid,
        'anime_id': normalized.animeId,
        'title': normalized.title,
        'poster_url': normalized.posterUrl,
        'banner_url': normalized.bannerUrl,
        'episode_number': normalized.episodeNumber,
        'episode_label': normalized.episodeLabel,
        'position_seconds': normalized.positionSeconds,
        'duration_seconds': normalized.durationSeconds,
        'updated_at': now.toIso8601String(),
      },
    );
    if (!_isOk(res)) {
      throw StateError(
        'Supabase watch_progress upsert failed (${res?.statusCode})',
      );
    }

    final existing = _progressCache[uid] ?? const <WatchProgressEntry>[];
    final next = <WatchProgressEntry>[
      normalized,
      ...existing.where((e) => e.animeId != docId),
    ];
    _emitProgress(uid, next);
    unawaited(_pruneExcessContinueWatching(uid));
  }

  Future<void> _pruneExcessContinueWatching(String uid) async {
    try {
      final res = await _request(
        'GET',
        'watch_progress',
        queryParameters: <String, dynamic>{
          'select': 'anime_id',
          'user_id': 'eq.$uid',
          'order': 'updated_at.desc',
          'offset': '$maxContinueWatchingItems',
          'limit': '50',
        },
      );
      if (!_isOk(res) || res!.data is! List) return;
      final staleIds = (res.data as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map((row) => (row['anime_id'] as String?)?.trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toList(growable: false);
      for (final staleId in staleIds) {
        await _request(
          'DELETE',
          'watch_progress',
          queryParameters: <String, dynamic>{
            'user_id': 'eq.$uid',
            'anime_id': 'eq.$staleId',
          },
        );
      }
    } catch (_) {
      // Best-effort pruning; query already limits to 10 items.
    }
  }

  Future<void> deleteWatchProgress(String uid, String docId) async {
    if (docId.isEmpty) return;
    await _request(
      'DELETE',
      'watch_progress',
      queryParameters: <String, dynamic>{
        'user_id': 'eq.$uid',
        'anime_id': 'eq.$docId',
      },
    );
    final existing = _progressCache[uid];
    if (existing != null) {
      _emitProgress(
        uid,
        existing.where((e) => e.animeId != docId).toList(growable: false),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Watch History (`public.watch_history`)
  // ---------------------------------------------------------------------------

  StreamController<List<WatchHistoryEntry>> _historyControllerFor(String uid) =>
      _historyControllers.putIfAbsent(
        uid,
        () => StreamController<List<WatchHistoryEntry>>.broadcast(),
      );

  void _emitHistory(String uid, List<WatchHistoryEntry> items) {
    final sorted = List<WatchHistoryEntry>.from(items)
      ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    final bounded = sorted.take(maxWatchHistoryItems).toList(growable: false);
    _historyCache[uid] = bounded;
    final ctrl = _historyControllers[uid];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(bounded);
    }
  }

  Future<List<WatchHistoryEntry>> refreshWatchHistory(String uid) async {
    final res = await _request(
      'GET',
      'watch_history',
      queryParameters: <String, dynamic>{
        'select':
            'entry_id,anime_id,title,poster_url,episode_number,episode_label,watched_minutes,watched_at',
        'user_id': 'eq.$uid',
        'order': 'watched_at.desc',
        'limit': '$maxWatchHistoryItems',
      },
    );
    if (!_isOk(res) || res!.data is! List) {
      return _historyCache[uid] ?? const <WatchHistoryEntry>[];
    }
    final list = (res.data as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .map(WatchHistoryEntry.fromSupabaseJson)
        .where((e) => e.id.isNotEmpty)
        .toList(growable: false);
    _emitHistory(uid, list);
    return list;
  }

  Stream<List<WatchHistoryEntry>> watchHistory(String uid) {
    final ctrl = _historyControllerFor(uid);
    return Stream<List<WatchHistoryEntry>>.multi((sink) {
      final cached = _historyCache[uid];
      if (cached != null) {
        sink.add(cached);
      }
      final sub = ctrl.stream.listen(
        sink.add,
        onError: (_) {},
      );
      unawaited(
        refreshWatchHistory(uid).then((list) {
          if (cached == null && !sink.isClosed) {
            sink.add(list);
          }
        }).catchError((Object _) {}),
      );
      sink.onCancel = sub.cancel;
    });
  }

  Future<void> recordCompletedEpisode({
    required String uid,
    required String docId,
    required String title,
    String? posterUrl,
    required int episodeNumber,
    required String episodeLabel,
    int watchedMinutes = 24,
    bool deleteActiveProgress = true,
  }) async {
    if (docId.isEmpty) return;
    final now = DateTime.now().toUtc();
    final safeEp = episodeNumber.clamp(0, 100000);
    final safeMinutes = watchedMinutes.clamp(0, 1440);
    final rawEntryId = '${docId}_ep_$safeEp';
    final entryId =
        rawEntryId.length > 200 ? rawEntryId.substring(0, 200) : rawEntryId;

    final entry = WatchHistoryEntry(
      id: entryId,
      animeId: docId,
      title: _clampRequiredText(title, 300, 'Tanpa Judul'),
      posterUrl: sanitizeHttpsUrl(posterUrl),
      episodeNumber: safeEp,
      episodeLabel: _clampRequiredText(
        episodeLabel,
        100,
        safeEp > 0 ? 'Ep $safeEp' : 'Movie',
      ),
      watchedMinutes: safeMinutes,
      watchedAt: now.toLocal(),
    );

    final res = await _request(
      'POST',
      'watch_history',
      queryParameters: const <String, dynamic>{'on_conflict': 'user_id,entry_id'},
      extraHeaders: const <String, String>{
        'Prefer': 'resolution=merge-duplicates,return=minimal',
      },
      data: <String, dynamic>{
        'user_id': uid,
        'entry_id': entry.id,
        'anime_id': entry.animeId,
        'title': entry.title,
        'poster_url': entry.posterUrl,
        'episode_number': entry.episodeNumber,
        'episode_label': entry.episodeLabel,
        'watched_minutes': entry.watchedMinutes,
        'watched_at': now.toIso8601String(),
      },
    );
    if (!_isOk(res)) {
      throw StateError(
        'Supabase watch_history upsert failed (${res?.statusCode})',
      );
    }

    final existing = _historyCache[uid] ?? const <WatchHistoryEntry>[];
    final next = <WatchHistoryEntry>[
      entry,
      ...existing.where((e) => e.id != entryId),
    ];
    _emitHistory(uid, next);

    if (deleteActiveProgress) {
      await deleteWatchProgress(uid, docId);
    }
  }

  Future<void> clearWatchHistory(String uid) async {
    final pRes = await _request(
      'DELETE',
      'watch_progress',
      queryParameters: <String, dynamic>{'user_id': 'eq.$uid'},
    );
    final hRes = await _request(
      'DELETE',
      'watch_history',
      queryParameters: <String, dynamic>{'user_id': 'eq.$uid'},
    );
    if (!_isOk(pRes) || !_isOk(hRes)) {
      throw StateError(
        'Supabase clearWatchHistory failed (${pRes?.statusCode}/${hRes?.statusCode})',
      );
    }
    _emitProgress(uid, const <WatchProgressEntry>[]);
    _emitHistory(uid, const <WatchHistoryEntry>[]);
  }

  // ---------------------------------------------------------------------------
  // One-Time Firestore -> Supabase Batch Importers (ignore-duplicates)
  // ---------------------------------------------------------------------------

  Future<void> importSavedAnime(
    String uid,
    List<SavedAnimeEntry> entries,
  ) async {
    if (!isConfigured || entries.isEmpty) return;
    final rows = entries
        .where((e) => e.id.trim().isNotEmpty)
        .take(maxSavedAnimeItems)
        .map((e) => <String, dynamic>{
              'user_id': uid,
              'anime_id': _clampRequiredText(e.id, 200, 'item'),
              'title': _clampRequiredText(e.title, 300, 'Tanpa Judul'),
              'poster_url': sanitizeHttpsUrl(e.posterUrl),
              'type': _clampRequiredText(e.type, 50, 'TV'),
              'status': _clampRequiredText(e.status, 50, 'Ongoing'),
              'rating': _clampNullableText(e.rating, 20),
              'genres': _sanitizeGenres(e.genres),
              'views': e.views.clamp(0, 2000000000),
              'current_episode': e.currentEpisode?.clamp(0, 100000),
              'saved_at': e.savedAt.toUtc().toIso8601String(),
            })
        .toList(growable: false);
    if (rows.isEmpty) return;
    final res = await _request(
      'POST',
      'saved_anime',
      queryParameters: const <String, dynamic>{'on_conflict': 'user_id,anime_id'},
      extraHeaders: const <String, String>{
        'Prefer': 'resolution=ignore-duplicates,return=minimal',
      },
      data: rows,
    );
    if (!_isOk(res)) {
      throw StateError(
        'Supabase saved_anime import failed (${res?.statusCode})',
      );
    }
    await refreshSavedAnime(uid);
  }

  Future<void> importWatchProgress(
    String uid,
    List<WatchProgressEntry> entries,
  ) async {
    if (!isConfigured || entries.isEmpty) return;
    final rows = entries
        .where((e) => e.animeId.trim().isNotEmpty)
        .take(maxContinueWatchingItems)
        .map((e) {
          final safeDuration = e.durationSeconds.clamp(1, 86400);
          final safePosition = e.positionSeconds.clamp(0, safeDuration);
          final safeEp = e.episodeNumber.clamp(0, 100000);
          return <String, dynamic>{
            'user_id': uid,
            'anime_id': _clampRequiredText(e.animeId, 200, 'item'),
            'title': _clampRequiredText(e.title, 300, 'Tanpa Judul'),
            'poster_url': sanitizeHttpsUrl(e.posterUrl),
            'banner_url': sanitizeHttpsUrl(e.bannerUrl),
            'episode_number': safeEp,
            'episode_label': _clampRequiredText(
              e.episodeLabel,
              100,
              safeEp > 0 ? 'EP $safeEp' : 'Movie',
            ),
            'position_seconds': safePosition,
            'duration_seconds': safeDuration,
            'updated_at': e.updatedAt.toUtc().toIso8601String(),
          };
        })
        .toList(growable: false);
    if (rows.isEmpty) return;
    final res = await _request(
      'POST',
      'watch_progress',
      queryParameters: const <String, dynamic>{'on_conflict': 'user_id,anime_id'},
      extraHeaders: const <String, String>{
        'Prefer': 'resolution=ignore-duplicates,return=minimal',
      },
      data: rows,
    );
    if (!_isOk(res)) {
      throw StateError(
        'Supabase watch_progress import failed (${res?.statusCode})',
      );
    }
    await refreshContinueWatching(uid);
  }

  Future<void> importWatchHistory(
    String uid,
    List<WatchHistoryEntry> entries,
  ) async {
    if (!isConfigured || entries.isEmpty) return;
    final rows = entries
        .where((e) => e.id.trim().isNotEmpty && e.animeId.trim().isNotEmpty)
        .take(maxWatchHistoryItems)
        .map((e) {
          final safeEp = e.episodeNumber.clamp(0, 100000);
          return <String, dynamic>{
            'user_id': uid,
            'entry_id': _clampRequiredText(e.id, 200, 'entry'),
            'anime_id': _clampRequiredText(e.animeId, 200, 'item'),
            'title': _clampRequiredText(e.title, 300, 'Tanpa Judul'),
            'poster_url': sanitizeHttpsUrl(e.posterUrl),
            'episode_number': safeEp,
            'episode_label': _clampRequiredText(
              e.episodeLabel,
              100,
              safeEp > 0 ? 'Ep $safeEp' : 'Movie',
            ),
            'watched_minutes': e.watchedMinutes.clamp(0, 1440),
            'watched_at': e.watchedAt.toUtc().toIso8601String(),
          };
        })
        .toList(growable: false);
    if (rows.isEmpty) return;
    final res = await _request(
      'POST',
      'watch_history',
      queryParameters: const <String, dynamic>{'on_conflict': 'user_id,entry_id'},
      extraHeaders: const <String, String>{
        'Prefer': 'resolution=ignore-duplicates,return=minimal',
      },
      data: rows,
    );
    if (!_isOk(res)) {
      throw StateError(
        'Supabase watch_history import failed (${res?.statusCode})',
      );
    }
    await refreshWatchHistory(uid);
  }
}
