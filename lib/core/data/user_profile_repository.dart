import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/anime_models.dart';
import '../models/user_profile_models.dart';
import 'supabase_watch_store.dart';

/// Hybrid user data layer for Leviathan:
/// - `users/{uid}` profile metadata & counters stay on Cloud Firestore.
/// - High-frequency `saved`, `watch_progress`, and `watch_history` route to
///   Supabase Postgres when `SUPABASE_URL` & `SUPABASE_ANON_KEY` are supplied
///   via `--dart-define`, or fall back transparently to Cloud Firestore.
class UserProfileRepository {
  UserProfileRepository({
    this._firestore,
    SupabaseWatchStore? supabaseStore,
  }) : _supabase = supabaseStore ?? SupabaseWatchStore.fromEnvironment();

  final FirebaseFirestore? _firestore;
  final SupabaseWatchStore? _supabase;
  final Set<String> _verifiedUserDocs = <String>{};
  final Set<String> _migratingUids = <String>{};

  static const String _migrationFlagPrefix = 'leviathan_sb_migrated_v1_';

  bool get usesSupabaseWatchStore => _supabase?.isConfigured ?? false;

  // User-document checks and retries can finish out of order. Only the newest
  // request may change the shared progress document for a given account/title.
  final _latestProgressWrite = <(String, String), Object>{};

  bool get isReady => _firestore != null || Firebase.apps.isNotEmpty;

  FirebaseFirestore? get _db =>
      _firestore ?? (isReady ? FirebaseFirestore.instance : null);

  DocumentReference<Map<String, dynamic>>? _userDoc(String uid) =>
      _db?.collection('users').doc(uid);

  CollectionReference<Map<String, dynamic>>? _savedCol(String uid) =>
      _userDoc(uid)?.collection('saved');

  CollectionReference<Map<String, dynamic>>? _progressCol(String uid) =>
      _userDoc(uid)?.collection('watch_progress');

  CollectionReference<Map<String, dynamic>>? _historyCol(String uid) =>
      _userDoc(uid)?.collection('watch_history');

  /// Sanitizes an anime/document identifier so `/` or `..` can never create
  /// multi-segment Firestore paths or throw `ArgumentError`.
  static String safeDocId(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final sanitized = trimmed
        .replaceAll('/', '_')
        .replaceAll('..', '_')
        .replaceAll(RegExp(r'\s+'), '_');
    return sanitized.length > 200 ? sanitized.substring(0, 200) : sanitized;
  }

  static String _clampRequiredText(String? raw, int maxLen, String fallback) {
    final trimmed = raw?.trim() ?? '';
    final effective = trimmed.isEmpty ? fallback : trimmed;
    return effective.length > maxLen ? effective.substring(0, maxLen) : effective;
  }

  /// Ensures URLs written to Firestore strictly use HTTPS without whitespace
  /// (matching `firestore.rules` `isValidUrl` and Android `cleartextTrafficPermitted="false"`).
  static String? _sanitizeHttpsUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.length > 2048 || trimmed.contains(RegExp(r'\s'))) return null;
    if (!trimmed.startsWith('https://')) return null;
    return trimmed;
  }

  /// Ensures `users/{uid}` exists and keeps basic Google profile metadata fresh.
  Future<void> updateDisplayName({
    required String uid,
    required String displayName,
  }) async {
    final docRef = _userDoc(uid);
    if (docRef == null) return;
    final trimmed = displayName.trim();
    if (trimmed.isEmpty || trimmed.length > 120) {
      throw const FormatException('Nama tampilan harus 1-120 karakter.');
    }
    await docRef.set(<String, dynamic>{
      'displayName': trimmed,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> ensureUserDocument(User user) async {
    final docRef = _userDoc(user.uid);
    if (docRef == null) return;

    final photo = _sanitizeHttpsUrl(normalizeGooglePhotoUrl(user.photoURL));
    final displayName = _clampRequiredText(
      user.displayName,
      120,
      'Pengguna Leviathan',
    );
    final email = user.email?.trim() ?? '';

    try {
      final snap = await docRef.get();
      if (!snap.exists) {
        await docRef.set(<String, dynamic>{
          'uid': user.uid,
          'displayName': displayName,
          'email': email,
          'photoUrl': photo,
          'provider': 'google',
          'totalWatchMinutes': 0,
          'watchedCount': 0,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        final existing = snap.data() ?? const <String, dynamic>{};
        final current = (existing['displayName'] as String?)?.trim() ?? '';
        final keptName = current.isEmpty ? displayName : current;
        final unchanged = existing['displayName'] == keptName &&
            existing['email'] == email &&
            existing['photoUrl'] == photo;
        if (!unchanged) {
          await docRef.set(<String, dynamic>{
            'uid': user.uid,
            'displayName': keptName,
            'email': email,
            'photoUrl': photo,
            'provider': 'google',
            'updatedAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        }
      }
      _verifiedUserDocs.add(user.uid);
    } catch (_) {
      // Gracefully ignore if offline or Firestore rules/database are still being provisioned.
    }

    if (usesSupabaseWatchStore) {
      unawaited(migrateFirestoreToSupabaseOnce(user.uid));
    }
  }

  /// One-time silent migration of legacy Firestore `saved`, `watch_progress`,
  /// and `watch_history` into Supabase Postgres (`ignore-duplicates`) so
  /// existing users keep their bookmarks and history after upgrading.
  Future<void> migrateFirestoreToSupabaseOnce(String uid) async {
    final sb = _supabase;
    if (sb == null || !sb.isConfigured || uid.trim().isEmpty) return;
    if (!_migratingUids.add(uid)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final flagKey = '$_migrationFlagPrefix$uid';
      if (prefs.getBool(flagKey) == true) return;

      final savedCol = _savedCol(uid);
      final progressCol = _progressCol(uid);
      final historyCol = _historyCol(uid);
      if (savedCol == null || progressCol == null || historyCol == null) {
        return;
      }

      // Force server read so an offline cold-start with empty local cache
      // can never mark migration done before real server data is fetched.
      const serverOnly = GetOptions(source: Source.server);
      final results = await Future.wait<QuerySnapshot<Map<String, dynamic>>>([
        savedCol
            .orderBy('savedAt', descending: true)
            .limit(maxSavedAnimeItems)
            .get(serverOnly),
        progressCol
            .orderBy('updatedAt', descending: true)
            .limit(maxContinueWatchingItems)
            .get(serverOnly),
        historyCol
            .orderBy('watchedAt', descending: true)
            .limit(maxWatchHistoryItems)
            .get(serverOnly),
      ]);

      final savedEntries = results[0]
          .docs
          .map(SavedAnimeEntry.fromFirestore)
          .where((e) => e.id.isNotEmpty)
          .toList(growable: false);
      final progressEntries = results[1]
          .docs
          .map(WatchProgressEntry.fromFirestore)
          .where((e) => e.animeId.isNotEmpty)
          .toList(growable: false);
      final historyEntries = results[2]
          .docs
          .map(WatchHistoryEntry.fromFirestore)
          .where((e) => e.id.isNotEmpty && e.animeId.isNotEmpty)
          .toList(growable: false);

      await Future.wait<void>([
        if (savedEntries.isNotEmpty) sb.importSavedAnime(uid, savedEntries),
        if (progressEntries.isNotEmpty)
          sb.importWatchProgress(uid, progressEntries),
        if (historyEntries.isNotEmpty)
          sb.importWatchHistory(uid, historyEntries),
      ]);

      await prefs.setBool(flagKey, true);
    } catch (_) {
      // Best-effort: leave flag unset so migration retries cleanly next launch.
    } finally {
      _migratingUids.remove(uid);
    }
  }

  /// Ensures `users/{uid}` exists with all Firestore-required profile fields
  /// before any WriteBatch increments `totalWatchMinutes` or `watchedCount`.
  /// Prevents `allow create` PERMISSION_DENIED failures that would abort the
  /// entire batch and lose watch progress / history.
  Future<bool> _ensureUserDocExistsForCounterUpdate(String uid) async {
    if (_verifiedUserDocs.contains(uid)) return true;
    final docRef = _userDoc(uid);
    if (docRef == null) return false;
    try {
      final snap = await docRef.get();
      if (snap.exists) {
        _verifiedUserDocs.add(uid);
        return true;
      }
      final currentUser =
          isReady ? FirebaseAuth.instance.currentUser : null;
      final matchesAuth = currentUser != null && currentUser.uid == uid;
      final displayName = matchesAuth
          ? _clampRequiredText(currentUser.displayName, 120, 'Pengguna Leviathan')
          : 'Pengguna Leviathan';
      final email = matchesAuth ? (currentUser.email?.trim() ?? '') : '';
      final photo = matchesAuth
          ? _sanitizeHttpsUrl(normalizeGooglePhotoUrl(currentUser.photoURL))
          : null;
      await docRef.set(<String, dynamic>{
        'uid': uid,
        'displayName': displayName,
        'email': email,
        'photoUrl': photo,
        'provider': 'google',
        'totalWatchMinutes': 0,
        'watchedCount': 0,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      _verifiedUserDocs.add(uid);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Real-time stream of aggregate user stats from `users/{uid}`.
  Stream<UserProfileStats?> watchUserStats(String uid) {
    final docRef = _userDoc(uid);
    if (docRef == null) return Stream<UserProfileStats?>.value(null);

    return docRef
        .snapshots()
        .map((snap) => snap.exists ? UserProfileStats.fromFirestore(snap) : null)
        .handleError((_) {});
  }

  static const int maxSavedAnimeItems = 100;
  static const int maxContinueWatchingItems = 10;
  static const int maxWatchHistoryItems = 60;

  /// Real-time stream of bookmarked anime from `users/{uid}/saved`
  /// (or Supabase `public.saved_anime` when configured).
  Stream<List<SavedAnimeEntry>> watchSavedAnime(String uid) {
    final sb = _supabase;
    if (sb != null && sb.isConfigured) {
      return sb.watchSavedAnime(uid);
    }
    final col = _savedCol(uid);
    if (col == null) {
      return Stream<List<SavedAnimeEntry>>.value(const <SavedAnimeEntry>[]);
    }

    return col
        .orderBy('savedAt', descending: true)
        .limit(maxSavedAnimeItems)
        .snapshots()
        .map((snapshot) {
      final list = snapshot.docs
          .map(SavedAnimeEntry.fromFirestore)
          .toList(growable: false);
      list.sort((a, b) => b.savedAt.compareTo(a.savedAt));
      return list;
    }).handleError((_) {});
  }

  /// Real-time stream of continue-watching items from `users/{uid}/watch_progress`
  /// (or Supabase `public.watch_progress` when configured), capped to 10 titles.
  Stream<List<WatchProgressEntry>> watchContinueWatching(String uid) {
    final sb = _supabase;
    if (sb != null && sb.isConfigured) {
      return sb.watchContinueWatching(uid);
    }
    final col = _progressCol(uid);
    if (col == null) {
      return Stream<List<WatchProgressEntry>>.value(
        const <WatchProgressEntry>[],
      );
    }

    return col
        .orderBy('updatedAt', descending: true)
        .limit(maxContinueWatchingItems)
        .snapshots()
        .map((snapshot) {
      final list = snapshot.docs
          .map(WatchProgressEntry.fromFirestore)
          .toList(growable: false);
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return list.take(maxContinueWatchingItems).toList(growable: false);
    }).handleError((_) {});
  }

  /// Real-time stream of completed watch history from `users/{uid}/watch_history`
  /// (or Supabase `public.watch_history` when configured).
  Stream<List<WatchHistoryEntry>> watchHistory(String uid) {
    final sb = _supabase;
    if (sb != null && sb.isConfigured) {
      return sb.watchHistory(uid);
    }
    final col = _historyCol(uid);
    if (col == null) {
      return Stream<List<WatchHistoryEntry>>.value(const <WatchHistoryEntry>[]);
    }

    return col
        .orderBy('watchedAt', descending: true)
        .limit(maxWatchHistoryItems)
        .snapshots()
        .map((snapshot) {
      final list = snapshot.docs
          .map(WatchHistoryEntry.fromFirestore)
          .toList(growable: false);
      list.sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
      return list;
    }).handleError((_) {});
  }

  /// Toggles an anime inside `users/{uid}/saved/{animeId}`
  /// (or Supabase `public.saved_anime` when configured).
  /// Returns `true` if now saved, `false` if removed.
  Future<bool> toggleSavedAnime(String uid, AnimeItem item) async {
    final docId = safeDocId(item.id);
    if (docId.isEmpty) return false;
    final sb = _supabase;
    if (sb != null && sb.isConfigured) {
      return sb.toggleSavedAnime(uid, item, docId: docId);
    }
    final col = _savedCol(uid);
    if (col == null) return false;

    final docRef = col.doc(docId);
    final snap = await docRef.get();
    if (snap.exists) {
      await docRef.delete();
      return false;
    }

    final entry = SavedAnimeEntry.fromAnimeItem(item);
    final data = entry.toFirestore()
      ..['id'] = docId
      ..['posterUrl'] = _sanitizeHttpsUrl(entry.posterUrl);
    await docRef.set(data);
    return true;
  }

  Future<void> removeSavedAnime(String uid, String animeId) async {
    final docId = safeDocId(animeId);
    if (docId.isEmpty) return;
    final sb = _supabase;
    if (sb != null && sb.isConfigured) {
      await sb.removeSavedAnime(uid, docId);
      return;
    }
    final col = _savedCol(uid);
    if (col == null) return;
    await col.doc(docId).delete();
  }

  /// Minutes earned after completion must not recreate active progress.
  Future<void> addWatchMinutes({
    required String uid,
    required int deltaWatchedMinutes,
  }) async {
    final delta = deltaWatchedMinutes.clamp(0, 1440);
    if (delta == 0 || uid.trim().isEmpty) return;
    final userDoc = _userDoc(uid);
    if (userDoc == null || !await _ensureUserDocExistsForCounterUpdate(uid)) {
      throw StateError('Watch counter unavailable');
    }
    final update = <String, dynamic>{
      'totalWatchMinutes': FieldValue.increment(delta),
      'updatedAt': FieldValue.serverTimestamp(),
    };
    try {
      await userDoc.update(update);
    } on FirebaseException catch (e) {
      if (e.code != 'not-found') rethrow;
      _verifiedUserDocs.remove(uid);
      if (!await _ensureUserDocExistsForCounterUpdate(uid)) rethrow;
      await userDoc.update(update);
    }
  }

  /// Saves active playback progress to `users/{uid}/watch_progress/{animeId}`
  /// and optionally increments aggregate `totalWatchMinutes` on `users/{uid}`.
  Future<void> saveWatchProgress({
    required String uid,
    required WatchProgressEntry entry,
    int deltaWatchedMinutes = 0,
  }) async {
    final docId = safeDocId(entry.animeId);
    if (docId.isEmpty) return;
    final safeDelta = deltaWatchedMinutes.clamp(0, 1440);
    final sb = _supabase;
    if (sb != null && sb.isConfigured) {
      final key = (uid, docId);
      final token = _latestProgressWrite[key] = Object();
      try {
        await sb.saveWatchProgress(uid: uid, docId: docId, entry: entry);
        if (safeDelta > 0) {
          await addWatchMinutes(
            uid: uid,
            deltaWatchedMinutes: safeDelta,
          ).catchError((Object _) {});
        }
      } finally {
        if (_latestProgressWrite[key] == token) _latestProgressWrite.remove(key);
      }
      return;
    }

    final db = _db;
    final col = _progressCol(uid);
    final userDoc = _userDoc(uid);
    if (col == null) return;

    final safeDuration = entry.durationSeconds.clamp(1, 86400);
    final safePosition = entry.positionSeconds.clamp(0, safeDuration);
    final safeEp = entry.episodeNumber.clamp(0, 100000);
    final progressData = entry.toFirestore()
      ..['animeId'] = docId
      ..['title'] = _clampRequiredText(entry.title, 300, 'Tanpa Judul')
      ..['posterUrl'] = _sanitizeHttpsUrl(entry.posterUrl)
      ..['bannerUrl'] = _sanitizeHttpsUrl(entry.bannerUrl)
      ..['episodeNumber'] = safeEp
      ..['episodeLabel'] = _clampRequiredText(
        entry.episodeLabel,
        100,
        safeEp > 0 ? 'EP $safeEp' : 'Movie',
      )
      ..['durationSeconds'] = safeDuration
      ..['positionSeconds'] = safePosition;

    final key = (uid, docId);
    final token = _latestProgressWrite[key] = Object();
    try {
      if (safeDelta > 0 && db != null && userDoc != null) {
        for (var attempt = 0; attempt < 2; attempt++) {
          final ready = await _ensureUserDocExistsForCounterUpdate(uid);
          if (_latestProgressWrite[key] != token) {
            if (ready) {
              await addWatchMinutes(uid: uid, deltaWatchedMinutes: safeDelta);
            }
            return;
          }
          if (!ready) break;
          try {
            final batch = db.batch();
            batch.set(col.doc(docId), progressData);
            batch.update(userDoc, <String, dynamic>{
              'totalWatchMinutes': FieldValue.increment(safeDelta),
              'updatedAt': FieldValue.serverTimestamp(),
            });
            await batch.commit();
            unawaited(_pruneExcessContinueWatching(uid));
            return;
          } on FirebaseException catch (e) {
            if (attempt != 0 || e.code != 'not-found') rethrow;
            _verifiedUserDocs.remove(uid);
          }
        }
      }
      await col.doc(docId).set(progressData);
      unawaited(_pruneExcessContinueWatching(uid));
    } finally {
      if (_latestProgressWrite[key] == token) _latestProgressWrite.remove(key);
    }
  }

  /// Keeps only the 10 most recent entries in `users/{uid}/watch_progress`.
  Future<void> _pruneExcessContinueWatching(String uid) async {
    final db = _db;
    final col = _progressCol(uid);
    if (db == null || col == null) return;
    try {
      final snap = await col.get();
      if (snap.docs.length <= maxContinueWatchingItems) return;
      final ordered = snap.docs
          .map((doc) => (doc: doc, entry: WatchProgressEntry.fromFirestore(doc)))
          .toList(growable: false)
        ..sort((a, b) => b.entry.updatedAt.compareTo(a.entry.updatedAt));
      final staleRefs = ordered
          .skip(maxContinueWatchingItems)
          .map((item) => item.doc.reference)
          .toList(growable: false);
      if (staleRefs.isNotEmpty) {
        await _deleteReferencesInChunks(db, staleRefs);
      }
    } catch (_) {
      // Best-effort pruning; stream already caps to 10 items.
    }
  }

  /// Marks an episode as completed, records history, clears active progress,
  /// and atomically increments `watchedCount` + `totalWatchMinutes`.
  Future<void> recordCompletedEpisode({
    required String uid,
    required String animeId,
    required String title,
    String? posterUrl,
    required int episodeNumber,
    required String episodeLabel,
    int watchedMinutes = 24,
  }) async {
    final docId = safeDocId(animeId);
    if (docId.isEmpty) return;
    final safeEp = episodeNumber.clamp(0, 100000);
    final safeMinutes = watchedMinutes.clamp(0, 1440);

    final sb = _supabase;
    if (sb != null && sb.isConfigured) {
      final key = (uid, docId);
      final token = _latestProgressWrite[key] = Object();
      try {
        await sb.recordCompletedEpisode(
          uid: uid,
          docId: docId,
          title: title,
          posterUrl: posterUrl,
          episodeNumber: safeEp,
          episodeLabel: episodeLabel,
          watchedMinutes: safeMinutes,
          deleteActiveProgress: _latestProgressWrite[key] == token,
        );
        final userDoc = _userDoc(uid);
        if (userDoc != null &&
            await _ensureUserDocExistsForCounterUpdate(uid)) {
          await userDoc.update(<String, dynamic>{
            'watchedCount': FieldValue.increment(1),
            'totalWatchMinutes': FieldValue.increment(safeMinutes),
            'updatedAt': FieldValue.serverTimestamp(),
          }).catchError((Object _) {});
        }
      } finally {
        if (_latestProgressWrite[key] == token) _latestProgressWrite.remove(key);
      }
      return;
    }

    final db = _db;
    final userDoc = _userDoc(uid);
    final historyCol = _historyCol(uid);
    final progressCol = _progressCol(uid);
    if (db == null ||
        userDoc == null ||
        historyCol == null ||
        progressCol == null) {
      return;
    }
    final rawHistoryId = '${docId}_ep_$safeEp';
    final historyId = rawHistoryId.length > 200
        ? rawHistoryId.substring(0, 200)
        : rawHistoryId;
    final historyDoc = historyCol.doc(historyId);
    final historyPayload = <String, dynamic>{
      'animeId': docId,
      'title': _clampRequiredText(title, 300, 'Tanpa Judul'),
      'posterUrl': _sanitizeHttpsUrl(posterUrl),
      'episodeNumber': safeEp,
      'episodeLabel': _clampRequiredText(
        episodeLabel,
        100,
        safeEp > 0 ? 'Ep $safeEp' : 'Movie',
      ),
      'watchedMinutes': safeMinutes,
      'watchedAt': FieldValue.serverTimestamp(),
    };

    final key = (uid, docId);
    final token = _latestProgressWrite[key] = Object();
    Future<void> commitCompletion({required bool includeUserStats}) async {
      final batch = db.batch();
      batch.set(historyDoc, historyPayload);
      if (_latestProgressWrite[key] == token) {
        batch.delete(progressCol.doc(docId));
      }
      if (includeUserStats) {
        batch.update(userDoc, <String, dynamic>{
          'watchedCount': FieldValue.increment(1),
          'totalWatchMinutes': FieldValue.increment(safeMinutes),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }

    final userDocReady = await _ensureUserDocExistsForCounterUpdate(uid);
    try {
      await commitCompletion(includeUserStats: userDocReady);
    } on FirebaseException catch (e) {
      if (userDocReady && e.code == 'not-found') {
        _verifiedUserDocs.remove(uid);
        final recreated = await _ensureUserDocExistsForCounterUpdate(uid);
        await commitCompletion(includeUserStats: recreated);
      } else {
        rethrow;
      }
    } finally {
      if (_latestProgressWrite[key] == token) _latestProgressWrite.remove(key);
    }
  }

  /// Deletes an arbitrarily large list of Firestore documents in chunks of
  /// <= 450 operations so `WriteBatch`'s 500-op hard limit is never exceeded.
  Future<void> _deleteReferencesInChunks(
    FirebaseFirestore db,
    List<DocumentReference<Map<String, dynamic>>> refs,
  ) async {
    const chunkSize = 450;
    for (var i = 0; i < refs.length; i += chunkSize) {
      final end = (i + chunkSize < refs.length) ? i + chunkSize : refs.length;
      final batch = db.batch();
      for (var j = i; j < end; j++) {
        batch.delete(refs[j]);
      }
      await batch.commit();
    }
  }

  /// Clears both `watch_progress` and `watch_history` for the user.
  Future<void> clearWatchHistory(String uid) async {
    final sb = _supabase;
    if (sb != null && sb.isConfigured) {
      await sb.clearWatchHistory(uid);
      return;
    }
    final db = _db;
    final progressCol = _progressCol(uid);
    final historyCol = _historyCol(uid);
    if (db == null || progressCol == null || historyCol == null) return;

    final progressSnap = await progressCol.get();
    final historySnap = await historyCol.get();
    final allRefs = <DocumentReference<Map<String, dynamic>>>[
      for (final doc in progressSnap.docs) doc.reference,
      for (final doc in historySnap.docs) doc.reference,
    ];
    if (allRefs.isEmpty) return;
    await _deleteReferencesInChunks(db, allRefs);
  }

  /// Clears all bookmarked anime in `users/{uid}/saved`
  /// (or Supabase `public.saved_anime` when configured).
  Future<void> clearSavedAnime(String uid) async {
    final sb = _supabase;
    if (sb != null && sb.isConfigured) {
      await sb.clearSavedAnime(uid);
      return;
    }
    final db = _db;
    final savedCol = _savedCol(uid);
    if (db == null || savedCol == null) return;

    final snap = await savedCol.get();
    if (snap.docs.isEmpty) return;
    await _deleteReferencesInChunks(
      db,
      snap.docs.map((d) => d.reference).toList(growable: false),
    );
  }

  /// Records watched anime genres into `users/{uid}` (`genreCounts` + `favoriteGenre`)
  /// so favorite genre stays synced across devices via Cloud Firestore.
  Future<void> recordWatchedGenres({
    required String uid,
    required Iterable<String> genres,
  }) async {
    final db = _db;
    final userDoc = _userDoc(uid);
    if (db == null || userDoc == null) return;
    final cleanGenres = genres
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty && g.length <= 64)
        .take(10)
        .toList(growable: false);
    if (cleanGenres.isEmpty) return;

    final ready = await _ensureUserDocExistsForCounterUpdate(uid);
    if (!ready) return;

    try {
      await db.runTransaction<void>((tx) async {
        final snap = await tx.get(userDoc);
        if (!snap.exists) return;
        final existing = snap.data()?['genreCounts'];
        final counts = <String, int>{};
        if (existing is Map) {
          existing.forEach((key, value) {
            if (key is! String || value is! num || !value.isFinite) return;
            final k = key.trim();
            final v = value.toInt();
            if (k.isNotEmpty && k.length <= 64 && v > 0) {
              counts[k] = v;
            }
          });
        }

        for (final genre in cleanGenres) {
          final count = counts[genre] ?? 0;
          if (count < 0x7fffffffffffffff) counts[genre] = count + 1;
        }

        // Keep map strictly bounded to 40 top genres (matching firestore.rules).
        final sorted = counts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        final bounded = <String, int>{
          for (final entry in sorted.take(40)) entry.key: entry.value,
        };

        tx.update(userDoc, <String, dynamic>{
          'genreCounts': bounded,
          'favoriteGenre': sorted.first.key,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (_) {
      // Best-effort sync; never interrupt video playback.
    }
  }
}
