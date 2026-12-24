import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_service.dart';
import '../../core/models/anime_models.dart';
import '../../core/models/user_profile_models.dart';
import '../../core/theme/leviathan_colors.dart';
import '../../core/update/app_update_dialog.dart';
import '../../core/update/app_update_provider.dart';
import '../../core/widgets/liquid_glass.dart';
import '../../core/widgets/leviathan_artwork.dart';
import '../../core/widgets/leviathan_icons.dart';
import '../../core/widgets/leviathan_refresh_pill.dart';
import '../../core/widgets/leviathan_shimmer.dart';
import '../../core/widgets/leviathan_toast.dart';
import '../detail/anime_detail_screen.dart';
import '../downloads/downloads_screen.dart';
import '../player/stream_player_screen.dart';
import '../community/providers/community_providers.dart';
import '../settings/app_settings_screen.dart';
import 'providers/profile_providers.dart';
import 'services/avatar_service.dart';

part 'widgets/profile_cards.dart';

enum _ProfileFilter { all, saved, history }

enum _SavedSortMode { newest, titleAsc, ratingDesc }

/// User profile screen backed by Firebase Auth and Cloud Firestore streams.
class ProfileView extends ConsumerStatefulWidget {
  const ProfileView({
    super.key,
    required this.onRequestLogout,
  });

  final VoidCallback onRequestLogout;

  @override
  ConsumerState<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends ConsumerState<ProfileView> {
  bool _uploadingAvatar = false;

  Future<void> _changeAvatar() async {
    if (_uploadingAvatar) return;
    setState(() => _uploadingAvatar = true);
    try {
      final changed = await changeAvatar();
      if (changed && mounted) {
        showLeviathanToast(context, message: 'Foto profil diperbarui.');
      }
    } catch (e) {
      if (mounted) {
        showLeviathanToast(context, message: 'Gagal ganti foto: $e');
      }
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  static const double _refreshTriggerOffset = 68.0;

  final ValueNotifier<double> _pullOffset = ValueNotifier<double>(0.0);
  _ProfileFilter _filter = _ProfileFilter.all;
  _SavedSortMode _sortMode = _SavedSortMode.newest;
  bool _manualRefreshing = false;
  bool _isPointerDown = false;
  bool _armedToRefresh = false;

  @override
  void dispose() {
    _pullOffset.dispose();
    super.dispose();
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (_manualRefreshing || notification.depth != 0) return false;
    final pixels = notification.metrics.pixels;

    if (notification is ScrollUpdateNotification) {
      final overscroll = pixels < 0 ? (-pixels).clamp(0.0, 140.0) : 0.0;
      if (overscroll != _pullOffset.value) {
        _pullOffset.value = overscroll;
      }
      if (_isPointerDown) {
        if (overscroll >= _refreshTriggerOffset && !_armedToRefresh) {
          _armedToRefresh = true;
          HapticFeedback.mediumImpact();
        } else if (overscroll < _refreshTriggerOffset * 0.72) {
          _armedToRefresh = false;
        }
      }
    } else if (notification is ScrollEndNotification) {
      if (!_isPointerDown && !_manualRefreshing) {
        _pullOffset.value = 0.0;
      }
    }
    return false;
  }

  void _handlePointerUpOrCancel() {
    _isPointerDown = false;
    final shouldRefresh = _armedToRefresh && !_manualRefreshing;
    _armedToRefresh = false;
    if (shouldRefresh) {
      _refreshProfile();
    }
  }

  Future<void> _refreshProfile() async {
    if (_manualRefreshing) return;
    setState(() => _manualRefreshing = true);
    _pullOffset.value = 0.0;

    final authService = ref.read(authServiceProvider);
    final user = authService.currentUser;
    try {
      await Future.wait<void>([
        if (user != null)
          Future.wait<void>([
            user.reload().timeout(const Duration(seconds: 2)).catchError((_) {}),
            ref
                .read(userProfileRepositoryProvider)
                .ensureUserDocument(user)
                .timeout(const Duration(seconds: 2))
                .catchError((_) {}),
          ]),
        Future<void>.delayed(const Duration(milliseconds: 650)),
      ]);
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() => _manualRefreshing = false);
      }
    }
  }

  void _cycleSortMode() {
    HapticFeedback.selectionClick();
    setState(() {
      _sortMode = switch (_sortMode) {
        _SavedSortMode.newest => _SavedSortMode.titleAsc,
        _SavedSortMode.titleAsc => _SavedSortMode.ratingDesc,
        _SavedSortMode.ratingDesc => _SavedSortMode.newest,
      };
    });
    final label = switch (_sortMode) {
      _SavedSortMode.newest => 'Diurutkan: Terbaru disimpan',
      _SavedSortMode.titleAsc => 'Diurutkan: Judul A-Z',
      _SavedSortMode.ratingDesc => 'Diurutkan: Rating tertinggi',
    };
    showLeviathanToast(
      context,
      message: label,
      icon: LucideIcons.arrow_up_down,
      tone: LeviathanToastTone.info,
      duration: const Duration(milliseconds: 1700),
    );
  }

  List<SavedAnimeEntry> _sortSaved(List<SavedAnimeEntry> input) {
    final copy = List<SavedAnimeEntry>.from(input);
    switch (_sortMode) {
      case _SavedSortMode.newest:
        copy.sort((a, b) => b.savedAt.compareTo(a.savedAt));
      case _SavedSortMode.titleAsc:
        copy.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case _SavedSortMode.ratingDesc:
        copy.sort((a, b) {
          final rb = double.tryParse(b.displayRating) ?? 0.0;
          final ra = double.tryParse(a.displayRating) ?? 0.0;
          return rb.compareTo(ra);
        });
    }
    return copy;
  }

  void _showInfoToast(String message) {
    showLeviathanToast(
      context,
      message: message,
      tone: LeviathanToastTone.info,
    );
  }

  void _openAnimeDetail(String animeId, {AnimeItem? seedItem}) {
    if (animeId.trim().isEmpty) return;
    HapticFeedback.lightImpact();
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/anime/${Uri.encodeComponent(animeId)}', extra: seedItem);
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AnimeDetailScreen(
            animeId: animeId,
            seedItem: seedItem,
          ),
        ),
      );
    }
  }

  Future<void> _confirmClearHistory(String uid) async {
    HapticFeedback.lightImpact();
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: LeviathanColors.surfaceCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: LeviathanColors.borderMedium),
          ),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Hapus Riwayat Tontonan?',
                  style: TextStyle(
                    color: LeviathanColors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Daftar Lanjutkan Menonton dan Riwayat Terakhir di akunmu akan dikosongkan.',
                  style: TextStyle(
                    color: LeviathanColors.textSecondary,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: LeviathanColors.textPrimary,
                          side: const BorderSide(
                            color: LeviathanColors.borderMedium,
                          ),
                          minimumSize: const Size.fromHeight(44),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text('Batal'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(dialogContext).pop(true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: LeviathanColors.errorCrimson,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(44),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text('Hapus'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (confirmed != true) return;
    try {
      await ref.read(userProfileRepositoryProvider).clearWatchHistory(uid);
      if (mounted) _showInfoToast('Riwayat tontonan berhasil dihapus.');
    } catch (_) {
      if (mounted) {
        _showInfoToast('Gagal menghapus riwayat. Periksa koneksi internetmu.');
      }
    }
  }

  AnimeItem _savedEntryToAnimeItem(SavedAnimeEntry entry) {
    return AnimeItem(
      id: entry.id,
      title: entry.title,
      posterUrl: entry.posterUrl,
      rating: entry.rating,
      type: entry.type,
      status: entry.status,
      genres: entry.genres,
      views: entry.views,
      currentEpisode: entry.currentEpisode,
    );
  }

  Future<void> _showSavedItemActions(
    String uid,
    SavedAnimeEntry item,
  ) async {
    HapticFeedback.lightImpact();
    await showLeviathanGlassSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const LeviathanGlassSheetGrabber(),
              const SizedBox(height: 12),
              LeviathanGlassSheetHeader(
                title: item.title,
                subtitle: '${item.metaLine} · ★ ${item.displayRating}',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    final continueItems =
                        ref.read(continueWatchingProvider).valueOrNull ??
                            const <WatchProgressEntry>[];
                    openAnimePlayback(
                      context,
                      _savedEntryToAnimeItem(item),
                      continueList: continueItems,
                    );
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: LeviathanColors.primaryPurple,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  icon: const LeviathanPlayIcon(size: 13),
                  label: const Text(
                    'Tonton Sekarang',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.of(sheetContext).pop();
                    try {
                      await ref
                          .read(userProfileRepositoryProvider)
                          .removeSavedAnime(uid, item.id);
                      if (mounted) {
                        _showInfoToast(
                          '${item.title} dihapus dari Tersimpan.',
                        );
                      }
                    } catch (_) {
                      if (mounted) {
                        _showInfoToast('Gagal memperbarui daftar tersimpan.');
                      }
                    }
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: LeviathanColors.dangerText,
                    side: BorderSide(
                      color: LeviathanColors.dangerText.withValues(alpha: 0.32),
                    ),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(LucideIcons.bookmark_minus, size: 16),
                  label: const Text(
                    'Hapus dari Tersimpan',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showEditProfileSheet({
    required String uid,
    required String currentDisplayName,
    required String currentUsername,
  }) async {
    HapticFeedback.lightImpact();
    final nameCtrl = TextEditingController(text: currentDisplayName);
    final usernameCtrl = TextEditingController(text: currentUsername);
    bool saving = false;

    await showLeviathanGlassSheet<void>(
      context: context,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                10,
                18,
                18 + MediaQuery.of(sheetContext).viewInsets.bottom,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const LeviathanGlassSheetGrabber(),
                    const SizedBox(height: 12),
                    LeviathanGlassSheetHeader(
                      title: 'Edit Profil',
                      subtitle: 'Ubah nama tampilan & username komunitas',
                      onClose: () => Navigator.of(sheetContext).pop(),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: nameCtrl,
                      maxLength: 120,
                      style: const TextStyle(color: LeviathanColors.textPrimary),
                      decoration: InputDecoration(
                        labelText: 'Nama Tampilan',
                        labelStyle: const TextStyle(color: LeviathanColors.textMuted),
                        filled: true,
                        fillColor: LeviathanColors.surfaceElevated,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: LeviathanColors.borderMedium),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: usernameCtrl,
                      maxLength: 20,
                      style: const TextStyle(color: LeviathanColors.textPrimary),
                      decoration: InputDecoration(
                        labelText: 'Username (tanpa @)',
                        hintText: 'huruf kecil, angka, underscore (3-20)',
                        hintStyle: const TextStyle(color: LeviathanColors.textMuted, fontSize: 12),
                        labelStyle: const TextStyle(color: LeviathanColors.textMuted),
                        filled: true,
                        fillColor: LeviathanColors.surfaceElevated,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: LeviathanColors.borderMedium),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton(
                        onPressed: saving
                            ? null
                            : () async {
                                final newName = nameCtrl.text.trim();
                                final rawUser = usernameCtrl.text.trim().toLowerCase().replaceAll('@', '');
                                setSheetState(() => saving = true);
                                try {
                                  if (newName.isNotEmpty && newName != currentDisplayName) {
                                    await ref
                                        .read(userProfileRepositoryProvider)
                                        .updateDisplayName(uid: uid, displayName: newName);
                                  }
                                  if (rawUser.isNotEmpty && rawUser != currentUsername) {
                                    await ref
                                        .read(communityRepositoryProvider)
                                        .claimUsername(uid: uid, rawUsername: rawUser);
                                  }
                                  if (sheetContext.mounted) {
                                    Navigator.of(sheetContext).pop();
                                  }
                                  if (mounted) {
                                    _showInfoToast('Profil berhasil diperbarui.');
                                  }
                                } on FormatException catch (e) {
                                  setSheetState(() => saving = false);
                                  if (mounted) _showInfoToast(e.message);
                                } on StateError catch (e) {
                                  setSheetState(() => saving = false);
                                  if (mounted) _showInfoToast(e.message);
                                } catch (_) {
                                  setSheetState(() => saving = false);
                                  if (mounted) _showInfoToast('Gagal menyimpan profil.');
                                }
                              },
                        style: FilledButton.styleFrom(
                          backgroundColor: LeviathanColors.primaryPurple,
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          saving ? 'Menyimpan...' : 'Simpan Perubahan',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    nameCtrl.dispose();
    usernameCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final user =
        ref.watch(authStateProvider).value ??
        ref.watch(authServiceProvider).currentUser;
    final statsAsync = ref.watch(userProfileStatsProvider);
    final savedAsync = ref.watch(savedAnimeProvider);
    final continueAsync = ref.watch(continueWatchingProvider);
    final historyAsync = ref.watch(watchHistoryProvider);

    final stats = statsAsync.value;
    final rawSaved = savedAsync.value ?? const <SavedAnimeEntry>[];
    final continueItems = continueAsync.value ?? const <WatchProgressEntry>[];
    final historyItems = historyAsync.value ?? const <WatchHistoryEntry>[];

    final savedItems = _sortSaved(rawSaved);
    final bottomInset = MediaQuery.of(context).padding.bottom + 108;

    final displayName = (stats?.displayName.isNotEmpty == true)
        ? stats!.displayName
        : (user?.displayName?.trim().isNotEmpty == true
            ? user!.displayName!.trim()
            : 'Pengguna Leviathan');
    final username = stats?.username ?? '';
    final email = (user?.email?.trim().isNotEmpty == true)
        ? user!.email!.trim()
        : (stats?.email.isNotEmpty == true
            ? stats!.email
            : 'Masuk dengan Akun Google');
    final photoUrl = normalizeGooglePhotoUrl(
      ref.watch(authServiceProvider).currentUser?.photoURL ??
          user?.photoURL ??
          stats?.photoUrl,
    );
    final initials = _buildInitials(displayName);

    final savedCount = savedItems.length;
    final watchedAnimeIds = <String>{
      for (final h in historyItems)
        if (h.animeId.trim().isNotEmpty) h.animeId.trim(),
      for (final c in continueItems)
        if (c.animeId.trim().isNotEmpty && c.positionSeconds >= 5)
          c.animeId.trim(),
    };
    final watchedCount = math.max(
      stats?.watchedCount ?? 0,
      math.max(historyItems.length, watchedAnimeIds.length),
    );
    final historyMinutes = historyItems.fold<int>(
      0,
      (sum, h) => sum + (h.watchedMinutes > 0 ? h.watchedMinutes : 0),
    );
    final continueMinutes = continueItems.fold<int>(
      0,
      (sum, c) =>
          sum +
          (c.positionSeconds >= 30
              ? (c.positionSeconds / 60).round().clamp(1, 180)
              : 0),
    );
    final effectiveTotalMinutes = math.max(
      stats?.totalWatchMinutes ?? 0,
      historyMinutes + continueMinutes,
    );
    final totalWatchLabel =
        UserProfileStats.formatWatchMinutes(effectiveTotalMinutes);

    final showContinue =
        _filter == _ProfileFilter.all || _filter == _ProfileFilter.history;
    final showSaved =
        _filter == _ProfileFilter.all || _filter == _ProfileFilter.saved;
    final showHistory =
        _filter == _ProfileFilter.all || _filter == _ProfileFilter.history;
    final showAccountSession = _filter == _ProfileFilter.all;

    final Widget body = _manualRefreshing
        ? LeviathanProfileSkeleton(
            key: const ValueKey<String>('profile_skeleton_refresh'),
            bottomInset: bottomInset,
          )
        : SafeArea(
            key: const ValueKey<String>('profile_content_loaded'),
            bottom: false,
            child: Listener(
              onPointerDown: (_) => _isPointerDown = true,
              onPointerUp: (_) => _handlePointerUpOrCancel(),
              onPointerCancel: (_) => _handlePointerUpOrCancel(),
              child: NotificationListener<ScrollNotification>(
                onNotification: _handleScrollNotification,
                child: ListView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: EdgeInsets.fromLTRB(0, 14, 0, bottomInset),
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Profile',
                                  style: TextStyle(
                                    color: LeviathanColors.textPrimary,
                                    fontSize: 26,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.5,
                                    height: 1.2,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Akun, koleksi & riwayat tontonan',
                                  style: TextStyle(
                                    color: LeviathanColors.textMuted,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w400,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          GestureDetector(
                            onTap: () {
                              HapticFeedback.lightImpact();
                              final router = GoRouter.maybeOf(context);
                              if (router != null) {
                                router.push('/settings');
                              } else {
                                Navigator.of(context).push<void>(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const AppSettingsScreen(),
                                  ),
                                );
                              }
                            },
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: LeviathanColors.surfaceCard,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                              child: const Icon(
                                LucideIcons.settings,
                                size: 18,
                                color: LeviathanColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Container(
                        decoration: BoxDecoration(
                          color: LeviathanColors.surfaceCard,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.07),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(17, 17, 17, 14),
                              child: Row(
                                children: [
                                  GestureDetector(
                                    onTap: user == null ? null : _changeAvatar,
                                    child: Stack(
                                      children: [
                                        _GoogleAvatarCircle(
                                          photoUrl: photoUrl,
                                          initials: initials,
                                        ),
                                        Positioned(
                                          right: 0,
                                          bottom: 0,
                                          child: Container(
                                            width: 18,
                                            height: 18,
                                            decoration: const BoxDecoration(
                                              color: Colors.black87,
                                              shape: BoxShape.circle,
                                            ),
                                            child: _uploadingAvatar
                                                ? const Padding(
                                                    padding: EdgeInsets.all(3),
                                                    child:
                                                        CircularProgressIndicator(
                                                      strokeWidth: 1.5,
                                                    ),
                                                  )
                                                : const Icon(
                                                    Icons.photo_camera,
                                                    size: 11,
                                                    color: Colors.white,
                                                  ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: LeviathanColors.textPrimary,
                                            fontSize: 16.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: -0.2,
                                            height: 1.2,
                                          ),
                                        ),
                                        if (username.isNotEmpty) ...[
                                          const SizedBox(height: 1),
                                          Text(
                                            '@$username',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: LeviathanColors.accentPurple,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 2),
                                        Text(
                                          email,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: LeviathanColors.textMuted,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w400,
                                          ),
                                        ),
                                        const SizedBox(height: 7),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 6,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 9,
                                                vertical: 3,
                                              ),
                                              decoration: BoxDecoration(
                                                color: LeviathanColors
                                                    .surfaceElevated,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                                border: Border.all(
                                                  color: Colors.white
                                                      .withValues(alpha: 0.08),
                                                ),
                                              ),
                                              child: const Text(
                                                'Akun Google',
                                                style: TextStyle(
                                                  color: LeviathanColors
                                                      .textSecondary,
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  height: 1.15,
                                                ),
                                              ),
                                            ),
                                            GestureDetector(
                                              onTap: () {
                                                if (user == null) return;
                                                _showEditProfileSheet(
                                                  uid: user.uid,
                                                  currentDisplayName:
                                                      displayName,
                                                  currentUsername: username,
                                                );
                                              },
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 9,
                                                  vertical: 3,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: LeviathanColors
                                                      .surfaceElevated,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          999),
                                                  border: Border.all(
                                                    color: LeviathanColors
                                                        .accentPurple
                                                        .withValues(
                                                            alpha: 0.45),
                                                  ),
                                                ),
                                                child: const Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      LucideIcons.pencil,
                                                      size: 11,
                                                      color: LeviathanColors
                                                          .accentPurple,
                                                    ),
                                                    SizedBox(width: 4),
                                                    Text(
                                                      'Edit Profil',
                                                      style: TextStyle(
                                                        color: LeviathanColors
                                                            .accentPurple,
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        height: 1.15,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: widget.onRequestLogout,
                                    child: Container(
                                      height: 34,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF2E203F),
                                        borderRadius:
                                            BorderRadius.circular(9999),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            LucideIcons.log_out,
                                            size: 13.5,
                                            color: LeviathanColors.dangerText,
                                          ),
                                          SizedBox(width: 6),
                                          Text(
                                            'Keluar',
                                            style: TextStyle(
                                              color: LeviathanColors.dangerText,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              height: 1,
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                            IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: _ProfileStatCell(
                                      value: '$savedCount',
                                      label: 'Tersimpan',
                                    ),
                                  ),
                                  const _VerticalStatDivider(),
                                  Expanded(
                                    child: _ProfileStatCell(
                                      value: '$watchedCount',
                                      label: 'Ditonton',
                                    ),
                                  ),
                                  const _VerticalStatDivider(),
                                  Expanded(
                                    child: _ProfileStatCell(
                                      value: totalWatchLabel,
                                      label: 'Total Nonton',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _ProfileSegmentedControl(
                        selected: _filter,
                        savedCount: savedCount,
                        onChanged: (next) {
                          HapticFeedback.selectionClick();
                          setState(() => _filter = next);
                        },
                      ),
                    ),
                    const SizedBox(height: 22),
                    if (showContinue) ...[
                      _ProfileSectionHeader(
                        title: 'Lanjutkan Menonton',
                        subtitle: 'Lanjut dari episode terakhir',
                        actionLabel:
                            (continueItems.isNotEmpty || historyItems.isNotEmpty)
                                ? 'Hapus riwayat'
                                : null,
                        onAction: user != null
                            ? () => _confirmClearHistory(user.uid)
                            : null,
                      ),
                      const SizedBox(height: 12),
                      if (continueItems.isNotEmpty)
                        SizedBox(
                          height: 152,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            physics: const BouncingScrollPhysics(),
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: continueItems.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 12),
                            itemBuilder: (context, index) {
                              final item = continueItems[index];
                              return _ContinueWatchingCard(
                                entry: item,
                                isPrimary: index == 0,
                                onTap: () => openWatchEntry(context, item),
                              );
                            },
                          ),
                        )
                      else
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 20),
                          child: _ProfileEmptyCard(
                            icon: LucideIcons.circle_play,
                            title: 'Belum ada tontonan berjalan',
                            subtitle:
                                'Episode yang kamu tonton akan otomatis tersimpan di akunmu.',
                          ),
                        ),
                      const SizedBox(height: 24),
                    ],
                    if (showSaved) ...[
                      _ProfileSectionHeader(
                        title: 'Daftar Tersimpan',
                        subtitle: '$savedCount judul ditandai · Sub Indo',
                        actionLabel:
                            savedItems.isNotEmpty ? 'Urutkan' : null,
                        onAction: _cycleSortMode,
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: savedItems.isNotEmpty
                            ? Container(
                                decoration: BoxDecoration(
                                  color: LeviathanColors.surfaceCard,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color:
                                        Colors.white.withValues(alpha: 0.07),
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: List<Widget>.generate(
                                    savedItems.length,
                                    (i) {
                                      final item = savedItems[i];
                                      return Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _SavedAnimeRow(
                                            entry: item,
                                            showPrimaryWatchButton: i == 0,
                                            onTap: () => _openAnimeDetail(
                                              item.id,
                                              seedItem:
                                                  _savedEntryToAnimeItem(item),
                                            ),
                                            onLongPress: user != null
                                                ? () => _showSavedItemActions(
                                                      user.uid,
                                                      item,
                                                    )
                                                : null,
                                            onTapWatch: () => openAnimePlayback(
                                              context,
                                              _savedEntryToAnimeItem(item),
                                              continueList: continueItems,
                                            ),
                                          ),
                                          if (i < savedItems.length - 1)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                left: 80,
                                              ),
                                              child: Container(
                                                height: 1,
                                                color: Colors.white
                                                    .withValues(alpha: 0.07),
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              )
                            : const _ProfileEmptyCard(
                                icon: LucideIcons.bookmark,
                                title: 'Daftar tersimpan masih kosong',
                                subtitle:
                                    'Ketuk tombol Simpan pada anime di Beranda agar muncul di sini.',
                              ),
                      ),
                      const SizedBox(height: 24),
                    ],
                    if (showHistory) ...[
                      const _ProfileSectionHeader(
                        title: 'Riwayat Terakhir',
                        subtitle: 'Episode yang baru selesai ditonton',
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: historyItems.isNotEmpty
                            ? Container(
                                decoration: BoxDecoration(
                                  color: LeviathanColors.surfaceCard,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color:
                                        Colors.white.withValues(alpha: 0.07),
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: List<Widget>.generate(
                                    historyItems.length,
                                    (i) {
                                      final item = historyItems[i];
                                      return Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _RecentHistoryRow(
                                            entry: item,
                                            onTap: () => _openAnimeDetail(
                                              item.animeId,
                                              seedItem: AnimeItem(
                                                id: item.animeId,
                                                title: item.title,
                                                posterUrl: item.posterUrl,
                                                currentEpisode:
                                                    item.episodeNumber,
                                              ),
                                            ),
                                          ),
                                          if (i < historyItems.length - 1)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                left: 74,
                                              ),
                                              child: Container(
                                                height: 1,
                                                color: Colors.white
                                                    .withValues(alpha: 0.06),
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              )
                            : const _ProfileEmptyCard(
                                icon: LucideIcons.history,
                                title: 'Belum ada riwayat selesai ditonton',
                                subtitle:
                                    'Episode yang selesai ditonton akan tercatat otomatis di sini.',
                              ),
                      ),
                      const SizedBox(height: 24),
                    ],
                    if (showAccountSession)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'AKUN & SESI',
                              style: TextStyle(
                                color: LeviathanColors.textMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.7,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              decoration: BoxDecoration(
                                color: LeviathanColors.surfaceCard,
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.07),
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                children: [
                                  InkWell(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      final router = GoRouter.maybeOf(context);
                                      if (router != null) {
                                        router.push('/downloads');
                                      } else {
                                        Navigator.of(context).push<void>(
                                          MaterialPageRoute<void>(
                                            builder: (_) =>
                                                const DownloadsScreen(),
                                          ),
                                        );
                                      }
                                    },
                                    child: const _ProfileActionRow(
                                      title: 'Daftar Unduhan Offline',
                                      subtitle:
                                          'Kelola episode siap tonton offline',
                                      actionText: 'Buka ›',
                                      actionColor: LeviathanColors.accentPurple,
                                    ),
                                  ),
                                  const _RowHairline(),
                                  InkWell(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      final router = GoRouter.maybeOf(context);
                                      if (router != null) {
                                        router.push('/settings');
                                      } else {
                                        Navigator.of(context).push<void>(
                                          MaterialPageRoute<void>(
                                            builder: (_) =>
                                                const AppSettingsScreen(),
                                          ),
                                        );
                                      }
                                    },
                                    child: const _ProfileActionRow(
                                      title: 'Pengaturan & Preferensi',
                                      subtitle:
                                          'Atur kualitas stream, cache & syarat',
                                      actionText: 'Buka ›',
                                      actionColor: LeviathanColors.accentPurple,
                                    ),
                                  ),
                                  const _RowHairline(),
                                  InkWell(
                                    onTap: () async {
                                      HapticFeedback.lightImpact();
                                      final service =
                                          ref.read(appUpdateServiceProvider);
                                      try {
                                        final result =
                                            await service.checkForUpdate();
                                        if (!context.mounted) return;
                                        if (result.hasUpdate) {
                                          await AppUpdateDialog.showIfNeeded(
                                            context,
                                            result: result,
                                            service: service,
                                          );
                                        } else {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                'Aplikasi sudah versi terbaru (v${result.currentVersionName} +${result.currentBuildNumber}).',
                                              ),
                                              backgroundColor:
                                                  LeviathanColors.surfaceElevated,
                                            ),
                                          );
                                        }
                                      } catch (_) {
                                        if (!context.mounted) return;
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Gagal memeriksa pembaruan. Cek koneksi internet kamu.',
                                            ),
                                            backgroundColor:
                                                LeviathanColors.errorCrimson,
                                          ),
                                        );
                                      }
                                    },
                                    child: const _ProfileActionRow(
                                      title: 'Cek Pembaruan Aplikasi',
                                      subtitle:
                                          'Periksa versi terbaru Leviathan Stream',
                                      actionText: 'Cek ›',
                                      actionColor: LeviathanColors.accentPurple,
                                    ),
                                  ),
                                  const _RowHairline(),
                                  InkWell(
                                    onTap: widget.onRequestLogout,
                                    child: _ProfileActionRow(
                                      title: 'Keluar dari Akun',
                                      titleColor: LeviathanColors.dangerText,
                                      subtitle: 'Akun Google ($email)',
                                      actionText: 'Keluar ›',
                                      actionColor: LeviathanColors.dangerText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );

    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 420),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: body,
        ),
        LeviathanRefreshGlassPill(
          pullOffsetListenable: _pullOffset,
          triggerOffset: _refreshTriggerOffset,
          isRefreshing: _manualRefreshing,
        ),
      ],
    );
  }

  static String _buildInitials(String name) {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return 'O';
    if (parts.length == 1) return parts[0][0].toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }
}
