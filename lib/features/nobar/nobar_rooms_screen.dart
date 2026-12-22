import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/theme/leviathan_colors.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/leviathan_artwork.dart';
import '../../../core/widgets/leviathan_refresh_pill.dart';
import '../../../core/widgets/leviathan_toast.dart';
import 'models/nobar_models.dart';
import 'nobar_player_screen.dart';
import 'services/nobar_api_service.dart';
import 'widgets/nobar_sheets.dart';

enum _NobarFilter { all, ongoing, movie }

/// `22 / Nobar - Daftar Room`: Live public room directory with auto-sync
/// polling, Liquid Glass pull-to-refresh, and Liquid Glass room-code join bar.
class NobarRoomsScreen extends ConsumerStatefulWidget {
  const NobarRoomsScreen({
    super.key,
    this.embeddedInShell = false,
    this.isActive = true,
  });

  final bool embeddedInShell;
  final bool isActive;

  @override
  ConsumerState<NobarRoomsScreen> createState() => _NobarRoomsScreenState();
}

class _NobarRoomsScreenState extends ConsumerState<NobarRoomsScreen>
    with WidgetsBindingObserver {
  static const double _refreshTriggerOffset = 84.0;
  static const Duration _realtimePollInterval = Duration(seconds: 5);

  final TextEditingController _codeCtrl = TextEditingController();
  final FocusNode _codeFocus = FocusNode();
  final ValueNotifier<double> _pullOffset = ValueNotifier<double>(0.0);

  _NobarFilter _filter = _NobarFilter.all;
  bool _submitting = false;
  bool _isPointerDown = false;
  bool _armedToRefresh = false;
  bool _manualRefreshing = false;
  bool _codeFocused = false;
  String _codeQuery = '';

  NobarRoomsListing? _liveListing;
  String? _loadError;
  bool _featureLocked = false;
  bool _initialLoading = true;
  bool _routeCurrent = false;
  bool _appResumed = true;
  bool _pollInFlight = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _codeFocus.addListener(_onFocusChanged);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appResumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _updatePolling();
  }

  @override
  void didUpdateWidget(NobarRoomsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) _updatePolling();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _updatePolling();
  }

  bool get _visible => widget.isActive && _routeCurrent && _appResumed;

  void _updatePolling() {
    if (!_visible) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    if (_pollTimer != null) return;
    _fetchRooms(silent: true);
    _pollTimer = Timer.periodic(_realtimePollInterval, (_) {
      if (!_manualRefreshing && !_submitting) _fetchRooms(silent: true);
    });
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_codeFocused != _codeFocus.hasFocus) {
      setState(() => _codeFocused = _codeFocus.hasFocus);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _codeFocus.removeListener(_onFocusChanged);
    _codeFocus.dispose();
    _codeCtrl.dispose();
    _pullOffset.dispose();
    super.dispose();
  }

  Future<void> _fetchRooms({required bool silent}) async {
    if (!_visible || _pollInFlight) return;
    _pollInFlight = true;
    if (!silent && _liveListing == null && mounted) {
      setState(() {
        _initialLoading = true;
        _loadError = null;
      });
    }
    try {
      final result = await ref.read(nobarApiServiceProvider).fetchPublicRooms();
      if (!mounted) return;
      setState(() {
        _liveListing = result;
        _loadError = null;
        _featureLocked = false;
        _initialLoading = false;
      });
    } on NobarApiException catch (e) {
      if (!mounted) return;
      if (e.isPlanLocked) {
        _pollTimer?.cancel();
        _pollTimer = null;
        setState(() {
          _liveListing = null;
          _featureLocked = true;
          _loadError = e.userMessage;
          _initialLoading = false;
        });
      } else {
        setState(() {
          _initialLoading = false;
          if (_liveListing == null) {
            _loadError = e.userMessage;
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initialLoading = false;
        if (_liveListing == null) {
          _loadError = e.toString();
        }
      });
    } finally {
      _pollInFlight = false;
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    final pixels = notification.metrics.pixels;
    if (!_manualRefreshing) {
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
    }
    return false;
  }

  void _handlePointerUpOrCancel() {
    _isPointerDown = false;
    final shouldRefresh = _armedToRefresh && !_manualRefreshing;
    _armedToRefresh = false;
    if (shouldRefresh) {
      _refreshRooms();
    }
  }

  Future<void> _refreshRooms() async {
    if (_manualRefreshing) return;
    setState(() => _manualRefreshing = true);
    _pullOffset.value = 0.0;
    try {
      await Future.wait<void>([
        _fetchRooms(silent: true),
        Future<void>.delayed(const Duration(milliseconds: 650)),
      ]);
    } finally {
      if (mounted) {
        setState(() => _manualRefreshing = false);
      }
    }
  }

  String _currentUserName() {
    final user = ref.read(authStateProvider).value ??
        ref.read(authServiceProvider).currentUser;
    final name = user?.displayName?.trim() ?? '';
    return name.isNotEmpty ? name : 'Penonton';
  }

  void _openNobarPlayer(NobarPlayerArgs args) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push('/nobar/room/${Uri.encodeComponent(args.roomCode)}', extra: args);
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => NobarPlayerScreen(args: args)),
      );
    }
  }

  Future<void> _handleCreateRoom() async {
    if (_submitting) return;
    HapticFeedback.lightImpact();
    final created = await showCreateNobarSheet(context);
    if (created == null || !mounted) return;

    setState(() => _submitting = true);
    try {
      final isMovie = created.anime.type.toLowerCase().contains('movie');
      final room = await ref.read(nobarApiServiceProvider).createRoom(
            hostName: _currentUserName(),
            roomName: created.roomName,
            animeId: created.anime.id,
            animeTitle: created.anime.title,
            episodeNumber: created.episodeNumber,
            privacy: created.privacy,
            category: isMovie ? 'movie' : 'ongoing',
            posterUrl: created.anime.posterUrl,
            bannerUrl: created.anime.bannerUrl ?? created.anime.posterUrl,
          );
      if (!mounted) return;
      _openNobarPlayer(
        NobarPlayerArgs(
          roomCode: room.code,
          roomName: room.roomName,
          animeId: room.animeId,
          animeTitle: room.animeTitle,
          episodeNumber: room.episodeNumber,
          hostName: room.hostName,
          initialRole: NobarRole.host,
          privacy: room.privacy,
          viewerCount: 1,
          posterUrl: room.posterUrl,
          bannerUrl: room.bannerUrl,
        ),
      );
    } on NobarApiException catch (e) {
      if (!mounted) return;
      if (e.isPlanLocked) {
        _pollTimer?.cancel();
        _pollTimer = null;
        setState(() {
          _liveListing = null;
          _featureLocked = true;
          _loadError = e.userMessage;
        });
      }
      showLeviathanToast(
        context,
        message: e.userMessage,
        icon: LucideIcons.circle_alert,
        tone: LeviathanToastTone.error,
      );
    } catch (_) {
      if (!mounted) return;
      showLeviathanToast(
        context,
        message: 'Gagal membuat room Nobar. Coba lagi.',
        icon: LucideIcons.wifi_off,
        tone: LeviathanToastTone.error,
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _handleJoinByCode() async {
    if (_submitting) return;
    final raw = _codeCtrl.text.trim().toUpperCase();
    if (raw.isEmpty) {
      showLeviathanToast(
        context,
        message: 'Masukkan kode room dulu (mis. OMN-A7K29P)',
        icon: LucideIcons.key_round,
        tone: LeviathanToastTone.warning,
      );
      return;
    }
    HapticFeedback.lightImpact();
    _codeFocus.unfocus();
    setState(() => _submitting = true);
    try {
      final room = await ref.read(nobarApiServiceProvider).getRoomByCode(raw);
      if (!mounted) return;
      _codeCtrl.clear();
      setState(() => _codeQuery = '');
      _openNobarPlayer(
        NobarPlayerArgs(
          roomCode: room.code,
          roomName: room.roomName,
          animeId: room.animeId,
          animeTitle: room.animeTitle,
          episodeNumber: room.episodeNumber,
          hostName: room.hostName,
          initialRole: NobarRole.guest,
          privacy: room.privacy,
          viewerCount: room.viewerCount + 1,
          posterUrl: room.posterUrl,
          bannerUrl: room.bannerUrl,
        ),
      );
    } on NobarApiException catch (e) {
      if (!mounted) return;
      if (e.isPlanLocked) {
        _pollTimer?.cancel();
        _pollTimer = null;
        setState(() {
          _liveListing = null;
          _featureLocked = true;
          _loadError = e.userMessage;
        });
      }
      showLeviathanToast(
        context,
        message: e.userMessage,
        icon: LucideIcons.key_round,
        tone: LeviathanToastTone.warning,
      );
    } catch (_) {
      if (!mounted) return;
      showLeviathanToast(
        context,
        message: 'Tidak dapat terhubung ke server Nobar.',
        icon: LucideIcons.wifi_off,
        tone: LeviathanToastTone.error,
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final listing = _liveListing;
    final allRooms = listing?.rooms ?? const <NobarRoomPreview>[];
    final rooms = allRooms.where((r) {
      switch (_filter) {
        case _NobarFilter.all:
          return true;
        case _NobarFilter.ongoing:
          return r.category == 'ongoing';
        case _NobarFilter.movie:
          return r.category == 'movie';
      }
    }).toList(growable: false);

    return Scaffold(
      backgroundColor: LeviathanColors.obsidian,
      body: Listener(
        onPointerDown: (_) => _isPointerDown = true,
        onPointerUp: (_) => _handlePointerUpOrCancel(),
        onPointerCancel: (_) => _handlePointerUpOrCancel(),
        child: Stack(
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: _handleScrollNotification,
              child: CustomScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      topInset + 16,
                      20,
                      bottomInset + (widget.embeddedInShell ? 116 : 32),
                    ),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate([
                        // Scrollable Editorial Header matching Anime Movie / Jadwal
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (!widget.embeddedInShell) ...[
                              GestureDetector(
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  final router = GoRouter.maybeOf(context);
                                  if (router != null && router.canPop()) {
                                    router.pop();
                                  } else {
                                    Navigator.of(context).maybePop();
                                  }
                                },
                                child: SizedBox(
                                  width: 38,
                                  height: 38,
                                  child: LiquidGlassSurface(
                                    borderRadius: BorderRadius.circular(9999),
                                    showShadow: false,
                                    blurSigma: 8,
                                    tintAlpha: 0.28,
                                    borderWidth: 1.1,
                                    child: const Center(
                                      child: Icon(
                                        LucideIcons.chevron_left,
                                        size: 19,
                                        color: LeviathanColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                            ],
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Nonton Bareng',
                                    style: TextStyle(
                                      color: LeviathanColors.textPrimary,
                                      fontSize: 27,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.6,
                                      height: 1.12,
                                    ),
                                  ),
                                  SizedBox(height: 3),
                                  Text(
                                    'Tonton anime bareng teman secara sinkron',
                                    style: TextStyle(
                                      color: LeviathanColors.textMuted,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            GestureDetector(
                              onTap: _submitting ? null : _handleCreateRoom,
                              child: Container(
                                height: 36,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 14),
                                decoration: BoxDecoration(
                                  color: LeviathanColors.primaryPurple,
                                  borderRadius: BorderRadius.circular(9999),
                                ),
                                child: const Center(
                                  child: Text(
                                    '+ Buat Room',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // Liquid Glass Room-Code Input + Liquid Glass Gabung Pill (matching Search UI)
                        Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 44,
                                child: LiquidGlassSurface(
                                  borderRadius: BorderRadius.circular(9999),
                                  blurSigma: 5.5,
                                  refraction: 0.85,
                                  dispersion: 0.5,
                                  tintAlpha: _codeFocused ? 0.34 : 0.24,
                                  borderWidth: _codeFocused ? 1.3 : 1.1,
                                  showShadow: false,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  child: Row(
                                    children: [
                                      AnimatedSwitcher(
                                        duration:
                                            const Duration(milliseconds: 180),
                                        child: Icon(
                                          LucideIcons.key_round,
                                          key: ValueKey<bool>(_codeFocused),
                                          size: 16,
                                          color: _codeFocused
                                              ? LeviathanColors.accentPurple
                                              : LeviathanColors.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(width: 9),
                                      Expanded(
                                        child: TextField(
                                          controller: _codeCtrl,
                                          focusNode: _codeFocus,
                                          textCapitalization:
                                              TextCapitalization.characters,
                                          textInputAction: TextInputAction.go,
                                          onChanged: (v) =>
                                              setState(() => _codeQuery = v),
                                          onSubmitted: (_) =>
                                              _handleJoinByCode(),
                                          cursorColor: LeviathanColors.accentPurple,
                                          style: const TextStyle(
                                            color: LeviathanColors.textPrimary,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                          decoration: const InputDecoration(
                                            hintText:
                                                'Masukkan kode room (OMN-...)',
                                            hintStyle: TextStyle(
                                              color: LeviathanColors.textMuted,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w400,
                                            ),
                                            border: InputBorder.none,
                                            enabledBorder: InputBorder.none,
                                            focusedBorder: InputBorder.none,
                                            filled: false,
                                            isDense: true,
                                            contentPadding: EdgeInsets.zero,
                                          ),
                                        ),
                                      ),
                                      AnimatedSwitcher(
                                        duration:
                                            const Duration(milliseconds: 160),
                                        transitionBuilder: (child, anim) =>
                                            ScaleTransition(
                                          scale: anim,
                                          child: FadeTransition(
                                            opacity: anim,
                                            child: child,
                                          ),
                                        ),
                                        child: _codeQuery.isNotEmpty
                                            ? GestureDetector(
                                                key: const ValueKey<String>(
                                                  'clear_code',
                                                ),
                                                onTap: () {
                                                  HapticFeedback
                                                      .selectionClick();
                                                  _codeCtrl.clear();
                                                  setState(
                                                    () => _codeQuery = '',
                                                  );
                                                },
                                                child: Container(
                                                  width: 24,
                                                  height: 24,
                                                  decoration: BoxDecoration(
                                                    color: Colors.white
                                                        .withValues(
                                                      alpha: 0.14,
                                                    ),
                                                    shape: BoxShape.circle,
                                                  ),
                                                  child: const Center(
                                                    child: Icon(
                                                      LucideIcons.x,
                                                      size: 12.5,
                                                      color: LeviathanColors
                                                          .textPrimary,
                                                    ),
                                                  ),
                                                ),
                                              )
                                            : const SizedBox.shrink(
                                                key: ValueKey<String>(
                                                  'no_clear_code',
                                                ),
                                              ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            GestureDetector(
                              onTap: _submitting ? null : _handleJoinByCode,
                              child: SizedBox(
                                height: 44,
                                child: LiquidGlassSurface(
                                  borderRadius: BorderRadius.circular(9999),
                                  blurSigma: 5.5,
                                  refraction: 0.85,
                                  dispersion: 0.5,
                                  tintAlpha: _codeQuery.trim().isNotEmpty
                                      ? 0.36
                                      : 0.26,
                                  borderWidth: 1.15,
                                  showShadow: false,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                  child: Center(
                                    child: _submitting
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: LeviathanColors.textPrimary,
                                            ),
                                          )
                                        : Text(
                                            'Gabung',
                                            style: TextStyle(
                                              color: _codeQuery
                                                      .trim()
                                                      .isNotEmpty
                                                  ? Colors.white
                                                  : LeviathanColors.textPrimary,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Category filter pills
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              _FilterPill(
                                label: 'Semua (${allRooms.length})',
                                active: _filter == _NobarFilter.all,
                                onTap: () =>
                                    setState(() => _filter = _NobarFilter.all),
                              ),
                              const SizedBox(width: 8),
                              _FilterPill(
                                label: 'Anime Ongoing',
                                active: _filter == _NobarFilter.ongoing,
                                onTap: () => setState(
                                  () => _filter = _NobarFilter.ongoing,
                                ),
                              ),
                              const SizedBox(width: 8),
                              _FilterPill(
                                label: 'Movie',
                                active: _filter == _NobarFilter.movie,
                                onTap: () => setState(
                                  () => _filter = _NobarFilter.movie,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),

                        const Text(
                          'Sedang Berlangsung',
                          style: TextStyle(
                            color: LeviathanColors.textPrimary,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          listing != null
                              ? '${rooms.length} room publik · ${listing.quota.activeRooms}/${listing.quota.maxRooms} slot aktif'
                              : 'Sinkron otomatis setiap 5 detik',
                          style: const TextStyle(
                            color: LeviathanColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (_initialLoading && listing == null)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 48),
                            child: Center(
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: LeviathanColors.primaryPurple,
                              ),
                            ),
                          )
                        else if (_featureLocked && listing == null)
                          _NobarStateCard(
                            icon: LucideIcons.lock,
                            title: 'Nobar Belum Tersedia',
                            subtitle:
                                'Fitur nonton bareng sedang dinonaktifkan sementara. Kamu tetap bisa nonton anime seperti biasa.',
                            actionLabel: 'Cek Ulang',
                            onAction: () => _fetchRooms(silent: false),
                          )
                        else if (_loadError != null && listing == null)
                          _NobarStateCard(
                            icon: LucideIcons.wifi_off,
                            title: 'Gagal memuat room Nobar',
                            subtitle: _loadError!,
                            actionLabel: 'Coba Lagi',
                            onAction: () => _fetchRooms(silent: false),
                          )
                        else if (rooms.isEmpty)
                          _NobarStateCard(
                            icon: LucideIcons.tv,
                            title: 'Belum ada room publik aktif',
                            subtitle:
                                'Buat room baru untuk nonton bareng atau masukkan kode room privat dari temanmu.',
                            actionLabel: '+ Buat Room',
                            onAction: _handleCreateRoom,
                          )
                        else
                          for (var i = 0; i < rooms.length; i++) ...[
                            _NobarRoomCard(
                              room: rooms[i],
                              highlightPrimary: i == 0,
                              onTap: () {
                                HapticFeedback.lightImpact();
                                _openNobarPlayer(
                                  NobarPlayerArgs(
                                    roomCode: rooms[i].code,
                                    roomName: rooms[i].roomName,
                                    animeId: rooms[i].animeId,
                                    animeTitle: rooms[i].animeTitle,
                                    episodeNumber: rooms[i].episodeNumber,
                                    hostName: rooms[i].hostName,
                                    initialRole: NobarRole.guest,
                                    privacy: rooms[i].privacy,
                                    viewerCount: rooms[i].viewerCount + 1,
                                    posterUrl: rooms[i].posterUrl,
                                    bannerUrl: rooms[i].bannerUrl,
                                  ),
                                );
                              },
                            ),
                            if (i < rooms.length - 1)
                              const SizedBox(height: 12),
                          ],
                      ]),
                    ),
                  ),
                ],
              ),
            ),

            // Top status bar fade matching Anime Movie
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: topInset + 22,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        LeviathanColors.obsidian,
                        LeviathanColors.obsidian.withValues(alpha: 0.72),
                        LeviathanColors.obsidian.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Liquid Glass Pull-to-Refresh Pill matching Home / Movie / Jadwal
            LeviathanRefreshGlassPill(
              pullOffsetListenable: _pullOffset,
              triggerOffset: _refreshTriggerOffset,
              isRefreshing: _manualRefreshing,
            ),
          ],
        ),
      ),
    );
  }
}

class _NobarStateCard extends StatelessWidget {
  const _NobarStateCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
      decoration: BoxDecoration(
        color: LeviathanColors.surfaceCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Column(
        children: [
          Icon(icon, size: 28, color: LeviathanColors.textMuted),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: LeviathanColors.textPrimary,
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: LeviathanColors.textMuted,
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          GestureDetector(
            onTap: onAction,
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: LeviathanColors.primaryPurple,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    actionLabel,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: active ? LeviathanColors.primaryPurple : LeviathanColors.surfaceCard,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active
                ? Colors.transparent
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              color: active ? Colors.white : LeviathanColors.textSecondary,
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _NobarRoomCard extends StatelessWidget {
  const _NobarRoomCard({
    required this.room,
    required this.highlightPrimary,
    required this.onTap,
  });

  final NobarRoomPreview room;
  final bool highlightPrimary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 124,
        decoration: BoxDecoration(
          color: LeviathanColors.surfaceCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.08),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 118,
              child: LeviathanArtwork(
                imageUrl: room.posterUrl,
                fit: BoxFit.cover,
              ),
            ),
            Positioned(
              left: 52,
              top: 0,
              bottom: 0,
              width: 68,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      LeviathanColors.surfaceCard.withValues(alpha: 0.0),
                      LeviathanColors.surfaceCard,
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 10,
              top: 10,
              child: LiquidGlassSurface(
                borderRadius: BorderRadius.circular(999),
                blurSigma: 5,
                tintAlpha: 0.55,
                tintColor: const Color(0xB8080A10),
                borderWidth: 1,
                showShadow: false,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: Color(0xFFEF4444),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'LIVE · ${room.viewerCount}/${room.maxParticipants}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned.fill(
              left: 116,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 13, 14, 13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      room.roomName.trim().isEmpty ||
                              room.roomName
                                  .toUpperCase()
                                  .contains(room.code.toUpperCase())
                          ? 'Room ${room.code}'
                          : '${room.roomName.trim()} · ${room.code}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: LeviathanColors.accentPurple,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${room.animeTitle} · EP ${room.episodeNumber}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: LeviathanColors.textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Host: ${room.hostName} · ${room.positionLabel} / ${room.durationLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: LeviathanColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      height: 28,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: highlightPrimary
                            ? LeviathanColors.primaryPurple
                            : const Color(0xFF1C2233),
                        borderRadius: BorderRadius.circular(999),
                        border: highlightPrimary
                            ? null
                            : Border.all(
                                color: Colors.white.withValues(alpha: 0.10),
                              ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Gabung Room ›',
                            style: TextStyle(
                              color: highlightPrimary
                                  ? Colors.white
                                  : LeviathanColors.textPrimary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
