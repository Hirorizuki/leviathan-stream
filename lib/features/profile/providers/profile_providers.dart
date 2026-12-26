import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/data/user_profile_repository.dart';
import '../../../core/models/user_profile_models.dart';

final userProfileRepositoryProvider = Provider<UserProfileRepository>((ref) {
  return UserProfileRepository();
});

final profileUserProvider = Provider<User?>((ref) {
  final auth = ref.watch(authStateProvider).unwrapPrevious();
  return auth.isLoading
      ? ref.read(authServiceProvider).currentUser
      : auth.valueOrNull;
});

final _profileUidProvider = Provider<String?>((ref) {
  return ref.watch(profileUserProvider)?.uid;
});

/// Ensures the user's Firestore profile document exists whenever a Google session is active.
final userProfileBootstrapProvider = FutureProvider<void>((ref) async {
  final user = ref.watch(profileUserProvider);
  if (user == null) return;
  await ref.read(userProfileRepositoryProvider).ensureUserDocument(user);
});

final userProfileStatsProvider = StreamProvider<UserProfileStats?>((ref) {
  final uid = ref.watch(_profileUidProvider);
  if (uid == null) return Stream<UserProfileStats?>.value(null);
  ref.watch(userProfileBootstrapProvider);
  return ref.watch(userProfileRepositoryProvider).watchUserStats(uid);
});

final savedAnimeProvider = StreamProvider<List<SavedAnimeEntry>>((ref) {
  final uid = ref.watch(_profileUidProvider);
  if (uid == null) {
    return Stream<List<SavedAnimeEntry>>.value(const <SavedAnimeEntry>[]);
  }
  return ref.watch(userProfileRepositoryProvider).watchSavedAnime(uid);
});

final continueWatchingProvider = StreamProvider<List<WatchProgressEntry>>((ref) {
  final uid = ref.watch(_profileUidProvider);
  if (uid == null) {
    return Stream<List<WatchProgressEntry>>.value(
      const <WatchProgressEntry>[],
    );
  }
  return ref.watch(userProfileRepositoryProvider).watchContinueWatching(uid);
});

final watchHistoryProvider = StreamProvider<List<WatchHistoryEntry>>((ref) {
  final uid = ref.watch(_profileUidProvider);
  if (uid == null) {
    return Stream<List<WatchHistoryEntry>>.value(const <WatchHistoryEntry>[]);
  }
  return ref.watch(userProfileRepositoryProvider).watchHistory(uid);
});

final isAnimeSavedProvider = Provider.family<bool, String>((ref, animeId) {
  final saved = ref.watch(savedAnimeProvider).unwrapPrevious().valueOrNull ??
      const <SavedAnimeEntry>[];
  return saved.any((item) => item.id == animeId);
});
