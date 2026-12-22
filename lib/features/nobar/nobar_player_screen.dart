import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/models/anime_detail_models.dart';
import '../../../core/services/device_controls_service.dart';
import '../../../core/theme/leviathan_colors.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/leviathan_artwork.dart';
import '../../../core/widgets/leviathan_refresh_pill.dart';
import '../../../core/widgets/leviathan_toast.dart';
import '../detail/providers/anime_detail_provider.dart';
import '../player/models/stream_models.dart';
import '../player/providers/player_providers.dart';
import '../player/widgets/player_episode_cards.dart';
import '../player/widgets/player_overlays.dart';
import '../player/widgets/player_stage_controls.dart';
import '../player/widgets/player_stage_huds.dart';
import 'models/nobar_models.dart';
import 'services/nobar_playback.dart';
import 'services/nobar_socket_client.dart';

enum _NobarTab { chat, participants, episodes }

class _FloatingEmojiParticle {
  const _FloatingEmojiParticle({
    required this.id,
    required this.emoji,
    required this.horizontalJitter,
    required this.swayPhase,
  });

  final int id;
  final String emoji;
  final double horizontalJitter;
  final double swayPhase;
}

/// Interactive Nobar Player supporting both Host and Peserta (Auto-Sync) views.
class NobarPlayerScreen extends ConsumerStatefulWidget {
  const NobarPlayerScreen({
    super.key,
    required this.args,
  });

  final NobarPlayerArgs args;

  @override
  ConsumerState<NobarPlayerScreen> createState() => _NobarPlayerScreenState();
}

class _NobarPlayerScreenState extends ConsumerState<NobarPlayerScreen> {
  late final NobarPlayback _playback;
  NobarRole get _role => _playback.isHost ? NobarRole.host : NobarRole.guest;
  int get _episodeNumber => _playback.episode;
  String get _hostName => _playback.hostName;
  _NobarTab _activeTab = _NobarTab.chat;
  bool _isPlaying = false;
  double get _speed => _playback.speed;
  String _selectedQuality = '720p';
  List<String> get _availableQualities => _streamData?.servers
      .where((s) => s.isDirectVideo && s.url.trim().isNotEmpty && s.quality.trim().isNotEmpty)
      .map((s) => s.quality).toSet().toList() ?? const [];
  SleepTimerMode _sleepTimerMode = SleepTimerMode.off;
  Timer? _sleepTimer;
  bool _lockEdgeGestures = false;
  bool _controlsVisible = true;
  Timer? _controlsHideTimer;
  bool _isLandscape = false;
  bool _handedOffToPip = false;
  double _dragToPipOffset = 0.0;
  int _lastHostOnlyToastMs = 0;

  // Episode tab sort, pagination & Liquid Glass pull-to-refresh
  static const double _refreshTriggerOffset = 84.0;
  final ValueNotifier<double> _epPullOffset = ValueNotifier<double>(0.0);
  bool _epPointerDown = false;
  bool _epArmedRefresh = false;
  bool _epRefreshing = false;
  bool _sortNewestFirst = false;
  int _episodeRangeIndex = 0;

  // Landscape screen lock (parity with StreamPlayerScreen)
  bool _isScreenLocked = false;
  bool _showUnlockPrompt = false;
  Timer? _unlockPromptTimer;

  // Brightness & Volume edge-swipe controls (parity with StreamPlayerScreen)
  double _brightness = 0.72;
  double _volume = 0.75;
  bool _showBrightnessHud = false;
  bool _showVolumeHud = false;
  bool? _verticalDragAdjustsBrightness;
  Timer? _gestureHudHideTimer;

  // Double-tap seek & Hold 2x speed (Host)
  bool _showDoubleTapRipple = false;
  bool _doubleTapForward = true;
  int _doubleTapSeconds = 0;
  int _doubleTapNonce = 0;
  Timer? _doubleTapHideTimer;
  bool _isHoldingFastSpeed = false;

  // Quality & Episode switch visual state
  bool _isEpisodeLoading = true;
  bool _isSwitchingQuality = false;
  String _switchFromQuality = '720p';
  String _switchToQuality = '720p';

  Duration _position = Duration.zero;
  Duration _buffered = Duration.zero;
  Duration _duration = const Duration(minutes: 24);
  final ValueNotifier<int> _clockTick = ValueNotifier<int>(0);
  int _lastTickEmitMs = 0;

  VideoPlayerController? _videoController;
  EpisodeStreamData? get _streamData => _playback.stream;
  bool _isBuffering = true;
  String? _streamError;
  bool _lastReportedBuffering = false;
  NobarSocketClient? get _socketClient => _handedOffToPip ? null : _playback.socket;
  NobarConnectionPhase get _connPhase => _playback.phase;
  int? _rttMs;

  final TextEditingController _chatCtrl = TextEditingController();
  final ScrollController _chatScrollCtrl = ScrollController();
  List<NobarChatMessage> get _messages => _playback.messages;
  List<NobarParticipant> get _liveParticipants => _playback.participants;
  final List<_FloatingEmojiParticle> _particles = <_FloatingEmojiParticle>[];
  int _particleSeq = 0;
  String? _typingUserName;
  Timer? _typingRemoteClearTimer;
  Timer? _typingLocalStopTimer;
  bool _isLocallyTyping = false;

  @override
  void initState() {
    super.initState();
    final adopted = widget.args.adoptedPlayback;
    if (adopted is NobarPlayback) {
      _playback = adopted;
      _playback.socket.ensureConnected();
    } else {
      Future<void>.microtask(() {
        if (mounted && !_handedOffToPip) {
          ref.read(floatingPipProvider.notifier).closePip();
        }
      });
      final args = widget.args;
      final container = ProviderScope.containerOf(context, listen: false);
      _playback = NobarPlayback(
        socket: NobarSocketClient(
          roomCode: args.roomCode,
          displayName: _currentDisplayName(),
          initialQuality: _selectedQuality,
          authService: ref.read(authServiceProvider),
        ),
        initialRole: args.initialRole,
        episode: args.episodeNumber,
        hostName: args.hostName,
        loadStream: (episode) => _resolveStream(container, args, episode),
      );
      _playback.socket.connect();
      _playback.reload();
    }
    if (!_playback.isHost) _activeTab = _NobarTab.participants;
    _playback.onEvent = _handleSocketEvent;
    _playback.addListener(_onPlaybackChanged);
    _onPlaybackChanged();
    _initDeviceControls();
  }

  static Future<EpisodeStreamData> _resolveStream(
    ProviderContainer container,
    NobarPlayerArgs args,
    int episode,
  ) async {
    var id = '${args.animeId}-ep-$episode';
    try {
      final detail = await container.read(
        animeDetailProvider(AnimeDetailArgs(animeId: args.animeId)).future,
      );
      final match = detail.episodes.where((e) => e.episodeNumber == episode).firstOrNull;
      if (match != null && match.episodeId.isNotEmpty) id = match.episodeId;
    } catch (_) {
      // A canonical episode slug still works when detail is unavailable.
    }
    return container.read(episodeStreamProvider(EpisodeStreamArgs(
      episodeId: id,
      animeTitle: args.animeTitle,
      episodeNumber: episode,
    )).future);
  }

  void _onPlaybackChanged() {
    if (!mounted || _handedOffToPip) return;
    final next = _playback.controller;
    final changed = next != _videoController;
    if (changed) {
      _videoController?.removeListener(_onVideoTick);
      _videoController = next;
      next?.addListener(_onVideoTick);
      _position = next?.value.position ?? Duration.zero;
      _duration = next?.value.duration ?? Duration.zero;
      _buffered = Duration.zero;
      _isPlaying = next?.value.isPlaying ?? false;
      _scheduleControlsHide();
    }
    setState(() {
      _isEpisodeLoading = _playback.loading && next == null;
      if (!_playback.loading) _isSwitchingQuality = false;
      if (changed || _playback.loading || _playback.error != null) {
        _isBuffering = _playback.loading || (next?.value.isBuffering ?? false);
        _streamError = _playback.error;
      }
      if (!_isSwitchingQuality) _selectedQuality = _playback.quality;
    });
  }

  void _detachPlayback() {
    _playback.onEvent = null;
    _playback.removeListener(_onPlaybackChanged);
    _videoController?.removeListener(_onVideoTick);
    _videoController = null;
  }

  void _showHostOnlyToast() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastHostOnlyToastMs < 2000) return;
    _lastHostOnlyToastMs = now;
    HapticFeedback.lightImpact();
    showLeviathanToast(
      context,
      message: 'Hanya Host yang bisa atur pemutar',
      icon: LucideIcons.lock,
      tone: LeviathanToastTone.info,
    );
  }

  void _enterFloatingPip() {
    if (_handedOffToPip) return;
    if (_isLandscape) {
      _toggleFullscreen();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _enterFloatingPip();
      });
      return;
    }
    if (!Navigator.of(context).canPop()) return;
    HapticFeedback.mediumImpact();
    final detail = ref
        .read(animeDetailProvider(AnimeDetailArgs(animeId: widget.args.animeId)))
        .valueOrNull;

    _handedOffToPip = true;
    _detachPlayback();

    final preservedNobarArgs = widget.args.copyWith(
      episodeNumber: _episodeNumber,
      hostName: _hostName,
      initialRole: _role,
      viewerCount: _liveParticipants.isNotEmpty
          ? _liveParticipants.length
          : widget.args.viewerCount,
    );

    ref.read(floatingPipProvider.notifier).enterPip(
          FloatingPipSession(
            animeId: widget.args.animeId,
            animeTitle: widget.args.animeTitle,
            episodeNumber: _episodeNumber,
            posterUrl: widget.args.posterUrl,
            bannerUrl: widget.args.bannerUrl ?? widget.args.posterUrl,
            positionSeconds: _position.inSeconds,
            durationSeconds:
                _duration.inSeconds > 0 ? _duration.inSeconds : 1440,
            isPlaying: _isPlaying,
            qualityLabel: _selectedQuality,
            detail: detail,
            nobarArgs: preservedNobarArgs,
          ),
          nobar: _playback,
        );

    if (mounted) {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _refreshStreamAndSync() async {
    HapticFeedback.lightImpact();
    _socketClient?.ensureConnected();
    await _playback.reload();
    if (!mounted || _handedOffToPip || _playback.error != null) return;
    showLeviathanToast(
      context,
      message: 'Stream & sinkronisasi room disegarkan',
      icon: LucideIcons.refresh_cw,
      tone: LeviathanToastTone.success,
    );
  }

  Future<void> _initDeviceControls() async {
    final state = await DeviceControlsService.getDeviceState();
    if (!mounted) return;
    setState(() {
      _brightness = state.brightness.clamp(0.05, 1.0);
      _volume = state.volume.clamp(0.0, 1.0);
    });
  }

  Future<void> _toggleFullscreen() async {
    final nextLandscape = !_isLandscape;
    setState(() => _isLandscape = nextLandscape);
    if (nextLandscape) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
    }
    _scheduleControlsHide();
  }

  void _handleVerticalDragStart(DragStartDetails details, double stageWidth) {
    if (_isScreenLocked) return;
    if (!_isLandscape) {
      // Portrait vertical drag down pulls player into Floating PiP mode.
      _verticalDragAdjustsBrightness = null;
      return;
    }
    if (_lockEdgeGestures) return;
    _verticalDragAdjustsBrightness = details.localPosition.dx < stageWidth * 0.5;
    _gestureHudHideTimer?.cancel();
    setState(() {
      _showBrightnessHud = _verticalDragAdjustsBrightness == true;
      _showVolumeHud = _verticalDragAdjustsBrightness == false;
    });
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details, double stageWidth) {
    if (_isScreenLocked) return;
    if (!_isLandscape) {
      final next = (_dragToPipOffset + (details.primaryDelta ?? 0.0))
          .clamp(0.0, 180.0);
      if (next != _dragToPipOffset) {
        setState(() => _dragToPipOffset = next);
      }
      return;
    }
    if (_lockEdgeGestures || _verticalDragAdjustsBrightness == null) return;
    final delta = -(details.primaryDelta ?? 0.0) / 180.0;
    if (_verticalDragAdjustsBrightness == true) {
      final next = (_brightness + delta).clamp(0.05, 1.0);
      setState(() {
        _brightness = next;
        _showBrightnessHud = true;
      });
      DeviceControlsService.setScreenBrightness(next);
    } else {
      final next = (_volume + delta).clamp(0.0, 1.0);
      setState(() {
        _volume = next;
        _showVolumeHud = true;
      });
      DeviceControlsService.setMediaVolume(next);
      if (!DeviceControlsService.isAndroid) {
        _videoController?.setVolume(next);
      }
    }
  }

  void _handleVerticalDragEnd([DragEndDetails? _]) {
    if (!_isLandscape && _dragToPipOffset > 0.0) {
      final shouldPip = _dragToPipOffset >= 96.0;
      setState(() => _dragToPipOffset = 0.0);
      if (shouldPip) {
        _enterFloatingPip();
      }
      return;
    }
    _verticalDragAdjustsBrightness = null;
    _gestureHudHideTimer?.cancel();
    _gestureHudHideTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      setState(() {
        _showBrightnessHud = false;
        _showVolumeHud = false;
      });
    });
  }

  void _toggleScreenLock() {
    HapticFeedback.lightImpact();
    _unlockPromptTimer?.cancel();
    setState(() {
      _isScreenLocked = !_isScreenLocked;
      _showUnlockPrompt = false;
      if (!_isScreenLocked) _controlsVisible = true;
    });
  }

  void _onTapLockedStage() {
    _unlockPromptTimer?.cancel();
    setState(() => _showUnlockPrompt = true);
    _unlockPromptTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showUnlockPrompt = false);
    });
  }

  bool _handleEpisodeScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    final pixels = notification.metrics.pixels;
    if (!_epRefreshing) {
      if (notification is ScrollUpdateNotification) {
        final overscroll = pixels < 0 ? (-pixels).clamp(0.0, 140.0) : 0.0;
        if (overscroll != _epPullOffset.value) {
          _epPullOffset.value = overscroll;
        }
        if (_epPointerDown) {
          if (overscroll >= _refreshTriggerOffset && !_epArmedRefresh) {
            _epArmedRefresh = true;
            HapticFeedback.mediumImpact();
          } else if (overscroll < _refreshTriggerOffset * 0.72) {
            _epArmedRefresh = false;
          }
        }
      } else if (notification is ScrollEndNotification) {
        if (!_epPointerDown && !_epRefreshing) {
          _epPullOffset.value = 0.0;
        }
      }
    }
    return false;
  }

  Future<void> _handleEpisodePointerUp() async {
    _epPointerDown = false;
    final shouldRefresh = _epArmedRefresh && !_epRefreshing;
    _epArmedRefresh = false;
    if (!shouldRefresh) return;
    setState(() => _epRefreshing = true);
    _epPullOffset.value = 0.0;
    try {
      await Future.wait<void>([
        _refreshStreamAndSync(),
        Future<void>.delayed(const Duration(milliseconds: 650)),
      ]);
    } finally {
      if (mounted) setState(() => _epRefreshing = false);
    }
  }

  void _handleDoubleTapSeek({required bool forward}) {
    if (_role != NobarRole.host) {
      _showHostOnlyToast();
      return;
    }
    HapticFeedback.selectionClick();
    final nextAccum = (_showDoubleTapRipple && _doubleTapForward == forward)
        ? _doubleTapSeconds + 10
        : 10;
    setState(() {
      _showDoubleTapRipple = true;
      _doubleTapForward = forward;
      _doubleTapSeconds = nextAccum;
      _doubleTapNonce += 1;
    });
    _hostSeekTo(
      _position + Duration(seconds: forward ? 10 : -10),
    );
    _doubleTapHideTimer?.cancel();
    _doubleTapHideTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      setState(() {
        _showDoubleTapRipple = false;
        _doubleTapSeconds = 0;
      });
    });
  }

  Future<void> _startHoldFastSpeed() async {
    if (_role != NobarRole.host) {
      _showHostOnlyToast();
      return;
    }
    if (_isHoldingFastSpeed) return;
    HapticFeedback.lightImpact();
    setState(() => _isHoldingFastSpeed = true);
    await _playback.setSpeed(2.0, temporary: true);
  }

  Future<void> _endHoldFastSpeed() async {
    if (!_isHoldingFastSpeed) return;
    setState(() => _isHoldingFastSpeed = false);
    await _playback.setSpeed(_speed);
  }

  String _currentDisplayName() {
    final user = ref.read(authStateProvider).value ??
        ref.read(authServiceProvider).currentUser;
    final name = user?.displayName?.trim() ?? '';
    return name.isNotEmpty ? name : 'Penonton';
  }

  void _handleSocketEvent(NobarSocketEvent event) {
    if (!mounted) return;
    switch (event) {
      case NobarPhaseEvent(:final phase, :final reason):
        if (phase == NobarConnectionPhase.disconnected &&
            reason != null &&
            reason.isNotEmpty) {
          showLeviathanToast(
            context,
            message: reason,
            icon: LucideIcons.wifi_off,
            tone: LeviathanToastTone.warning,
          );
        }
      case NobarRoomStateEvent():
      case NobarChatEvent():
        _scrollChatToBottom();
      case NobarSyncEvent():
      case NobarParticipantsEvent():
        break;
      case NobarReactionEvent(:final emoji):
        _spawnLocalReactionParticle(emoji);
      case NobarTypingEvent(:final userName, :final isTyping):
        _typingRemoteClearTimer?.cancel();
        if (isTyping && userName.isNotEmpty) {
          setState(() => _typingUserName = userName);
          _typingRemoteClearTimer = Timer(const Duration(seconds: 4), () {
            if (mounted) setState(() => _typingUserName = null);
          });
        } else if (!isTyping && _typingUserName == userName) {
          setState(() => _typingUserName = null);
        }
      case NobarHostTransferredEvent():
        if (_playback.isHost) {
          showLeviathanToast(
            context,
            message: 'Host keluar · Kamu sekarang menjadi Host room',
            icon: LucideIcons.crown,
            tone: LeviathanToastTone.info,
          );
        }
        _scrollChatToBottom();
      case NobarLatencyEvent(:final rttMs):
        if (_rttMs != rttMs) {
          setState(() => _rttMs = rttMs);
        }
      case NobarErrorEvent(:final message):
        showLeviathanToast(
          context,
          message: message,
          icon: LucideIcons.circle_alert,
          tone: LeviathanToastTone.warning,
        );
    }
  }

  void _onVideoTick() {
    final vc = _videoController;
    if (vc == null || !mounted) return;
    final val = vc.value;

    if (val.hasError) {
      final nearEof = _duration.inSeconds > 30 &&
          (_duration.inSeconds - _position.inSeconds) <= 2;
      if (nearEof) {
        if (_sleepTimerMode == SleepTimerMode.endOfEpisode) {
          _cancelSleepTimer();
        }
        setState(() {
          _isBuffering = false;
          _isPlaying = false;
        });
        return;
      }
      setState(() {
        _isBuffering = false;
        _streamError = 'Pemutar mengalami gangguan. Ketuk untuk memuat ulang.';
      });
      return;
    }

    _position = val.position;
    if (val.duration > Duration.zero) {
      _duration = val.duration;
    }
    if (val.buffered.isNotEmpty) {
      _buffered = val.buffered.last.end;
    }

    final nowBuffering = val.isBuffering;
    if (nowBuffering != _isBuffering || val.isPlaying != _isPlaying) {
      setState(() {
        _isBuffering = nowBuffering;
        _isPlaying = val.isPlaying;
      });
      _reportStatusIfChanged(buffering: nowBuffering);
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastTickEmitMs >= 350) {
      _lastTickEmitMs = nowMs;
      _clockTick.value += 1;
    }
  }

  void _reportStatusIfChanged({required bool buffering}) {
    if (buffering == _lastReportedBuffering) return;
    _lastReportedBuffering = buffering;
    _socketClient?.sendStatus(
      status: buffering ? 'buffering' : 'synced',
      quality: _selectedQuality,
    );
  }

  void _scheduleControlsHide() {
    _controlsHideTimer?.cancel();
    if (!_isPlaying) return;
    _controlsHideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _isPlaying) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) {
      _scheduleControlsHide();
    } else {
      _controlsHideTimer?.cancel();
    }
  }

  Future<void> _hostTogglePlayPause() async {
    await _playback.toggle();
    if (mounted && !_handedOffToPip) _scheduleControlsHide();
  }

  Future<void> _hostSeekTo(Duration target) async {
    if (_role != NobarRole.host) return;
    final maxSafe = _duration > const Duration(seconds: 5)
        ? _duration - const Duration(seconds: 2)
        : _duration;
    final clamped = Duration(
      milliseconds: target.inMilliseconds.clamp(0, maxSafe.inMilliseconds),
    );
    await _playback.seek(clamped);
    if (!mounted || _handedOffToPip) return;
    _clockTick.value += 1;
    _scheduleControlsHide();
  }

  void _cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
  }

  void _configureSleepTimer(SleepTimerMode mode) {
    _cancelSleepTimer();
    final mins = switch (mode) {
      SleepTimerMode.minutes15 => 15,
      SleepTimerMode.minutes30 => 30,
      SleepTimerMode.minutes60 => 60,
      SleepTimerMode.off || SleepTimerMode.endOfEpisode => 0,
    };
    if (mins > 0) {
      _sleepTimer = Timer(Duration(minutes: mins), () {
        if (!mounted) return;
        _videoController?.pause();
        setState(() {
          _sleepTimerMode = SleepTimerMode.off;
          _isPlaying = false;
        });
        showLeviathanToast(
          context,
          message: 'Timer tidur aktif · Pemutar dijeda',
          icon: LucideIcons.moon,
        );
      });
    }
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _controlsHideTimer?.cancel();
    _gestureHudHideTimer?.cancel();
    _doubleTapHideTimer?.cancel();
    _unlockPromptTimer?.cancel();
    _typingRemoteClearTimer?.cancel();
    _typingLocalStopTimer?.cancel();
    if (!_handedOffToPip) {
      _detachPlayback();
      _playback.dispose();
    }
    _epPullOffset.dispose();
    _clockTick.dispose();
    _chatCtrl.dispose();
    _chatScrollCtrl.dispose();
    DeviceControlsService.setScreenBrightness(null);
    if (_isLandscape) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
    }
    super.dispose();
  }

  List<NobarParticipant> _participants() => _liveParticipants;

  void _scrollChatToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScrollCtrl.hasClients) {
        _chatScrollCtrl.animateTo(
          _chatScrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _onChatTextChanged(String value) {
    final hasText = value.trim().isNotEmpty;
    if (hasText && !_isLocallyTyping) {
      _isLocallyTyping = true;
      _socketClient?.sendTyping(true);
    }
    _typingLocalStopTimer?.cancel();
    if (hasText) {
      _typingLocalStopTimer = Timer(const Duration(seconds: 2), () {
        if (_isLocallyTyping) {
          _isLocallyTyping = false;
          _socketClient?.sendTyping(false);
        }
      });
    } else if (_isLocallyTyping) {
      _isLocallyTyping = false;
      _socketClient?.sendTyping(false);
    }
  }

  void _sendMessage() {
    final text = _chatCtrl.text.trim();
    if (text.isEmpty) return;
    HapticFeedback.selectionClick();
    _typingLocalStopTimer?.cancel();
    if (_isLocallyTyping) {
      _isLocallyTyping = false;
      _socketClient?.sendTyping(false);
    }
    _socketClient?.sendChat(text);
    _chatCtrl.clear();
  }

  void _spawnReaction(String emoji) {
    HapticFeedback.lightImpact();
    _socketClient?.sendReaction(emoji);
  }

  void _spawnLocalReactionParticle(String emoji) {
    final rand = math.Random();
    final particle = _FloatingEmojiParticle(
      id: ++_particleSeq,
      emoji: emoji,
      horizontalJitter: (rand.nextDouble() - 0.5) * 44.0,
      swayPhase: rand.nextDouble() * math.pi * 2,
    );
    setState(() {
      _particles.add(particle);
      if (_particles.length > 10) {
        _particles.removeAt(0);
      }
    });
  }

  void _removeParticle(int id) {
    if (!mounted) return;
    setState(() {
      _particles.removeWhere((p) => p.id == id);
    });
  }

  String _sleepTimerLabel() {
    return switch (_sleepTimerMode) {
      SleepTimerMode.off => 'Mati',
      SleepTimerMode.minutes15 => '15 mnt',
      SleepTimerMode.minutes30 => '30 mnt',
      SleepTimerMode.minutes60 => '60 mnt',
      SleepTimerMode.endOfEpisode => 'Akhir EP',
    };
  }

  Future<void> _openSpeedPicker() async {
    if (_role != NobarRole.host) return;
    final chosen = await showPlaybackSpeedSheet(
      context,
      currentSpeed: _speed,
    );
    if (chosen != null && mounted) {
      await _playback.setSpeed(chosen);
      if (!mounted || _handedOffToPip) return;
      showLeviathanToast(
        context,
        message: 'Kecepatan putar ${chosen == chosen.roundToDouble() ? '${chosen.toInt()}x' : '${chosen}x'}',
        icon: LucideIcons.gauge,
      );
    }
  }

  Future<void> _openSleepTimerPicker() async {
    final chosen = await showSleepTimerSheet(
      context,
      currentMode: _sleepTimerMode,
      activeRemainingLabel:
          _sleepTimerMode == SleepTimerMode.off ? null : _sleepTimerLabel(),
    );
    if (chosen != null && mounted) {
      setState(() => _sleepTimerMode = chosen);
      _configureSleepTimer(chosen);
      showLeviathanToast(
        context,
        message: chosen == SleepTimerMode.off
            ? 'Timer tidur dimatikan'
            : 'Timer tidur: ${_sleepTimerLabel()}',
        icon: LucideIcons.moon,
      );
    }
  }

  Future<void> _openQualityPicker() async {
    final options = _availableQualities.isNotEmpty
        ? _availableQualities
        : const <String>['1080p', '720p', '480p', '360p'];
    final chosen = await showLeviathanGlassSheet<String>(
      context: context,
      maxWidth: 420,
      builder: (ctx) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const LeviathanGlassSheetGrabber(),
              const SizedBox(height: 12),
              LeviathanGlassSheetHeader(
                title: 'Kualitas Video',
                subtitle: 'Resolusi lokal perangkatmu saat Nobar',
                onClose: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(height: 14),
              for (final q in options) ...[
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Navigator.of(ctx).pop(q);
                  },
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: q == _selectedQuality
                          ? LeviathanColors.primaryPurple.withValues(alpha: 0.16)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            q,
                            style: TextStyle(
                              color: q == _selectedQuality
                                  ? LeviathanColors.accentPurple
                                  : LeviathanColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (q == _selectedQuality)
                          const Icon(
                            LucideIcons.check,
                            size: 16,
                            color: LeviathanColors.accentPurple,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              if (_isScreenLocked)
                Positioned.fill(
                  child: PlayerScreenLockOverlay(
                    showPrompt: _showUnlockPrompt,
                    onTapStage: _onTapLockedStage,
                    onUnlock: _toggleScreenLock,
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (chosen != null && mounted && chosen != _selectedQuality) {
      final prevQuality = _selectedQuality;
      setState(() {
        _selectedQuality = chosen;
        _isSwitchingQuality = true;
        _switchFromQuality = prevQuality;
        _switchToQuality = chosen;
      });
      await _playback.reload(quality: chosen);
      if (!mounted || _handedOffToPip || _playback.error != null) return;
      showLeviathanToast(
        context,
        message: 'Kualitas diubah ke $chosen',
        icon: LucideIcons.sliders_horizontal,
      );
    }
  }

  Future<void> _openSettingsHub() async {
    HapticFeedback.lightImpact();
    final isHost = _role == NobarRole.host;
    await showLeviathanGlassSheet<void>(
      context: context,
      maxWidth: 440,
      builder: (ctx) {
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const LeviathanGlassSheetGrabber(),
              const SizedBox(height: 12),
              LeviathanGlassSheetHeader(
                title: 'Pengaturan Pemutar',
                subtitle: isHost
                    ? 'Host · Room ${widget.args.roomCode}'
                    : 'Peserta · Room ${widget.args.roomCode}',
                onClose: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(height: 14),
              _SettingsCardGroup(
                rows: [
                  _SettingsHubRow(
                    icon: LucideIcons.sliders_horizontal,
                    title: 'Kualitas Video',
                    value: _selectedQuality,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _openQualityPicker();
                    },
                  ),
                  if (isHost)
                    _SettingsHubRow(
                      icon: LucideIcons.gauge,
                      title: 'Kecepatan Putar',
                      value: _speed == _speed.roundToDouble()
                          ? '${_speed.toInt()}x'
                          : '${_speed}x',
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _openSpeedPicker();
                      },
                    ),
                  _SettingsHubRow(
                    icon: LucideIcons.moon,
                    title: 'Timer Tidur',
                    value: _sleepTimerLabel(),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _openSleepTimerPicker();
                    },
                  ),
                  _SettingsHubRow(
                    icon: _lockEdgeGestures
                        ? LucideIcons.lock
                        : LucideIcons.lock_open,
                    title: 'Kunci Geser Cahaya & Volume',
                    value: _lockEdgeGestures ? 'Dikunci' : 'Aktif',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      setState(() => _lockEdgeGestures = !_lockEdgeGestures);
                    },
                  ),
                  _SettingsHubRow(
                    icon: LucideIcons.picture_in_picture_2,
                    title: 'Mode Popup (PiP)',
                    value: 'Jendela mini',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _enterFloatingPip();
                    },
                  ),
                  _SettingsHubRow(
                    icon: LucideIcons.refresh_cw,
                    title: 'Segarkan Stream & Sinkron',
                    value: 'Muat ulang',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _refreshStreamAndSync();
                    },
                  ),
                  _SettingsHubRow(
                    icon: LucideIcons.maximize_2,
                    title: _isLandscape ? 'Keluar Layar Penuh' : 'Layar Penuh',
                    value: _isLandscape ? 'Portrait' : 'Landscape',
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _toggleFullscreen();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _SettingsCardGroup(
                rows: [
                  _SettingsHubRow(
                    icon: LucideIcons.copy,
                    title: 'Salin Kode Room',
                    value: widget.args.roomCode,
                    onTap: () {
                      Clipboard.setData(
                        ClipboardData(text: widget.args.roomCode),
                      );
                      Navigator.of(ctx).pop();
                      showLeviathanToast(
                        context,
                        message: 'Kode ${widget.args.roomCode} disalin',
                        icon: LucideIcons.copy,
                        tone: LeviathanToastTone.success,
                      );
                    },
                  ),
                ],
              ),
              if (_isScreenLocked)
                Positioned.fill(
                  child: PlayerScreenLockOverlay(
                    showPrompt: _showUnlockPrompt,
                    onTapStage: _onTapLockedStage,
                    onUnlock: _toggleScreenLock,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  String _formatClock(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _buildEpisodesTab(bool isHost, double bottomInset) {
    final detailAsync = ref.watch(
      animeDetailProvider(AnimeDetailArgs(animeId: widget.args.animeId)),
    );
    final detail = detailAsync.valueOrNull;
    final rawEpisodes = (detail != null && detail.episodes.isNotEmpty)
        ? detail.episodes
        : List<AnimeEpisode>.generate(
            12,
            (i) => AnimeEpisode(
              episodeNumber: i + 1,
              episodeId: '${widget.args.animeId}-ep-${i + 1}',
              title: 'Episode ${i + 1}',
              durationLabel: '24:00',
            ),
          );
    final ordered = _sortNewestFirst
        ? rawEpisodes.reversed.toList(growable: false)
        : rawEpisodes;
    const chunkSize = 50;
    final rangeCount =
        ordered.length > chunkSize ? (ordered.length / chunkSize).ceil() : 1;
    final activeRange = _episodeRangeIndex.clamp(0, rangeCount - 1);
    final startIdx = activeRange * chunkSize;
    final endIdx = math.min(startIdx + chunkSize, ordered.length);
    final visibleEpisodes = ordered.sublist(startIdx, endIdx);
    final fallbackImg = detail?.bannerUrl ??
        detail?.posterUrl ??
        widget.args.bannerUrl ??
        widget.args.posterUrl;

    return Listener(
      key: const ValueKey<String>('nobar_tab_episodes'),
      onPointerDown: (_) => _epPointerDown = true,
      onPointerUp: (_) => _handleEpisodePointerUp(),
      onPointerCancel: (_) => _handleEpisodePointerUp(),
      child: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: _handleEpisodeScrollNotification,
            child: ListView(
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 24),
              children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Daftar Episode',
                      style: TextStyle(
                        color: LeviathanColors.textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${ordered.length} episode · Sub Indo',
                      style: const TextStyle(
                        color: LeviathanColors.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (ordered.length > 1)
                MiniHeaderPill(
                  label: _sortNewestFirst ? 'Terbaru' : 'Terlama',
                  trailingIcon: LucideIcons.arrow_up_down,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _sortNewestFirst = !_sortNewestFirst;
                      _episodeRangeIndex = 0;
                    });
                  },
                ),
            ],
          ),
          if (rangeCount > 1) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List<Widget>.generate(rangeCount, (rIdx) {
                  final rStart = rIdx * chunkSize;
                  final rEnd = math.min(rStart + chunkSize, ordered.length);
                  final firstNum = ordered[rStart].episodeNumber;
                  final lastNum = ordered[rEnd - 1].episodeNumber;
                  final active = rIdx == activeRange;
                  return Padding(
                    padding: EdgeInsets.only(right: rIdx < rangeCount - 1 ? 8 : 0),
                    child: GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _episodeRangeIndex = rIdx);
                      },
                      child: Container(
                        height: 30,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: active
                              ? LeviathanColors.primaryPurple
                              : LeviathanColors.surfaceCard,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: active
                                ? Colors.transparent
                                : Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Center(
                          child: Text(
                            '$firstNum–$lastNum',
                            style: TextStyle(
                              color: active
                                  ? Colors.white
                                  : LeviathanColors.textSecondary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ],
          const SizedBox(height: 12),
          for (var i = 0; i < visibleEpisodes.length; i++) ...[
            PlayerVerticalEpisodeRow(
              episode: visibleEpisodes[i],
              isActive: visibleEpisodes[i].episodeNumber == _episodeNumber,
              imageUrl: visibleEpisodes[i].thumbnailUrl ?? fallbackImg,
              assetPath: detail?.assetBanner ?? detail?.assetPoster,
              durationBadge: (visibleEpisodes[i].durationLabel?.isNotEmpty == true)
                  ? visibleEpisodes[i].durationLabel!
                  : '24:00',
              onTap: () {
                if (!isHost) {
                  _showHostOnlyToast();
                  return;
                }
                final ep = visibleEpisodes[i];
                HapticFeedback.selectionClick();
                if (ep.episodeNumber == _episodeNumber) return;
                _playback.changeEpisode(ep.episodeNumber);
              },
            ),
            if (i < visibleEpisodes.length - 1) const SizedBox(height: 10),
          ],
        ],
      ),
          ),
          LeviathanRefreshGlassPill(
            pullOffsetListenable: _epPullOffset,
            triggerOffset: _refreshTriggerOffset,
            isRefreshing: _epRefreshing,
            topOffsetExtra: -MediaQuery.of(context).padding.top,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 80;
    final isHost = _role == NobarRole.host;
    final participants = _participants();

    final stageContent = LayoutBuilder(
      builder: (context, constraints) {
        final stageWidth = constraints.maxWidth > 0 ? constraints.maxWidth : 360.0;
        final isBufferingUi = (_isBuffering || _isEpisodeLoading) &&
            !_isSwitchingQuality &&
            _streamError == null &&
            !_showDoubleTapRipple;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          onDoubleTapDown: (details) {
            final forward = details.localPosition.dx >= stageWidth * 0.5;
            _handleDoubleTapSeek(forward: forward);
          },
          onLongPressStart: (_) => _startHoldFastSpeed(),
          onLongPressEnd: (_) => _endHoldFastSpeed(),
          onLongPressCancel: _endHoldFastSpeed,
          onVerticalDragStart: (details) =>
              _handleVerticalDragStart(details, stageWidth),
          onVerticalDragUpdate: (details) =>
              _handleVerticalDragUpdate(details, stageWidth),
          onVerticalDragEnd: _handleVerticalDragEnd,
          onVerticalDragCancel: _handleVerticalDragEnd,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_videoController != null &&
                  _videoController!.value.isInitialized)
                Builder(
                  builder: (_) {
                    final sz = _videoController!.value.size;
                    final aspect = sz.height > 0 ? sz.width / sz.height : 16 / 9;
                    final isUltrawideHd = sz.height >= 1000 && aspect > 1.85;
                    Widget video = Center(
                      child: AspectRatio(
                        aspectRatio: aspect,
                        child: VideoPlayer(_videoController!),
                      ),
                    );
                    if (isUltrawideHd) {
                      video = ClipRect(
                        child: Align(
                          alignment: Alignment.topCenter,
                          heightFactor: 0.984,
                          child: video,
                        ),
                      );
                    }
                    return video;
                  },
                )
              else
                LeviathanArtwork(
                  imageUrl: widget.args.bannerUrl ?? widget.args.posterUrl,
                  fit: BoxFit.cover,
                ),

              // Software brightness dimmer fallback on non-Android platforms
              if (!DeviceControlsService.isAndroid && _brightness < 0.99)
                IgnorePointer(
                  child: Container(
                    color: Colors.black.withValues(
                      alpha: ((1.0 - _brightness) * 0.65).clamp(0.0, 0.58),
                    ),
                  ),
                ),

              // Scrim gradients when HUD controls are visible
              IgnorePointer(
                ignoring: !_controlsVisible,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 180),
                  opacity: _controlsVisible ? 1.0 : 0.0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.35, 0.65, 1.0],
                        colors: [
                          Colors.black.withValues(alpha: 0.72),
                          Colors.transparent,
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.82),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              if (_streamError != null)
                IgnorePointer(
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.48),
                  ),
                ),

              // Double-tap seek ripple (Host)
              Positioned.fill(
                child: PlayerDoubleTapSeekOverlay(
                  isForward: _doubleTapForward,
                  accumulatedSeconds: _doubleTapSeconds,
                  visible: _showDoubleTapRipple,
                  tapNonce: _doubleTapNonce,
                  isLandscape: _isLandscape,
                ),
              ),

              // Brightness & Volume vertical gesture HUD
              Positioned.fill(
                child: PlayerGestureHudOverlay(
                  brightness: _brightness,
                  volume: _volume,
                  showBrightness: _showBrightnessHud,
                  showVolume: _showVolumeHud,
                ),
              ),

              // Hold 2x Speed pill (Host)
              Positioned(
                top: _isLandscape ? 18 : 12,
                left: 0,
                right: 0,
                child: Center(
                  child: PlayerFastForwardPill(
                    visible: _isHoldingFastSpeed,
                  ),
                ),
              ),

              // Buffering / Episode Switch Liquid Glass HUD
              if (isBufferingUi)
                Center(
                  child: PlayerBufferingHud(
                    isInitialLoad: _isEpisodeLoading || _streamData == null,
                    qualityLabel: _selectedQuality,
                    bufferedLabel: _duration.inSeconds > 0 && !_isEpisodeLoading
                        ? 'Buffer ${formatPlayerClock(_buffered)}'
                        : 'Memuat Episode $_episodeNumber...',
                    isLandscape: _isLandscape,
                  ),
                ),

              // Quality Hot-Swap Liquid Glass HUD
              if (_isSwitchingQuality)
                Center(
                  child: PlayerResolutionSwitchHud(
                    fromQuality: _switchFromQuality,
                    toQualityBadge: _switchToQuality,
                    tagLabel: 'Nobar',
                    positionLabel: formatPlayerClock(_position),
                    bitrateLabel: _switchToQuality,
                    isLandscape: _isLandscape,
                  ),
                ),

              // Error Liquid Glass HUD with Retry & Switch Quality
              if (_streamError != null)
                Center(
                  child: PlayerStreamErrorHud(
                    detailMessage: _streamError!,
                    onRetry: () => _playback.reload(),
                    onSwitchServer: _openQualityPicker,
                    secondaryLabel: 'Ganti Kualitas',
                    isLandscape: _isLandscape,
                  ),
                ),

              // Top Bar (Back, Title, Sleep Timer, PiP, 1x for Host, Gear)
              if (_controlsVisible && !_isScreenLocked)
                Positioned(
                  top: _isLandscape ? 14 : 10,
                  left: _isLandscape ? 20 : 12,
                  right: _isLandscape ? 20 : 12,
                  child: SafeArea(
                    top: _isLandscape,
                    bottom: false,
                    child: Row(
                      children: [
                        StageCircleButton(
                          icon: LucideIcons.chevron_left,
                          size: _isLandscape ? 36 : 32,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            if (_isLandscape) {
                              _toggleFullscreen();
                            } else {
                              Navigator.of(context).maybePop();
                            }
                          },
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            'EP $_episodeNumber · ${widget.args.animeTitle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: _isLandscape ? 13.5 : 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (_sleepTimerMode != SleepTimerMode.off) ...[
                          const SizedBox(width: 6),
                          StagePillButton(
                            onTap: _openSleepTimerPicker,
                            fillColor:
                                LeviathanColors.primaryPurple.withValues(alpha: 0.85),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  LucideIcons.moon,
                                  size: 11,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _sleepTimerLabel(),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(width: 8),
                        StageCircleButton(
                          icon: LucideIcons.picture_in_picture_2,
                          size: _isLandscape ? 34 : 30,
                          iconSize: 14,
                          onTap: _enterFloatingPip,
                        ),
                        if (isHost) ...[
                          const SizedBox(width: 6),
                          StagePillButton(
                            onTap: _openSpeedPicker,
                            child: Text(
                              _speed == _speed.roundToDouble()
                                  ? '${_speed.toInt()}x'
                                  : '${_speed}x',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(width: 6),
                        StageCircleButton(
                          icon: LucideIcons.settings,
                          size: _isLandscape ? 34 : 30,
                          iconSize: 14,
                          onTap: _openSettingsHub,
                        ),
                      ],
                    ),
                  ),
                ),

              // Host-only center controls (hidden during buffering/switching/gesture HUD/lock)
              if (isHost &&
                  _controlsVisible &&
                  !_isScreenLocked &&
                  !isBufferingUi &&
                  !_isSwitchingQuality &&
                  _streamError == null &&
                  !_showDoubleTapRipple &&
                  !_showBrightnessHud &&
                  !_showVolumeHud)
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SeekCircleButton(
                        label: '-10s',
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _hostSeekTo(
                            _position - const Duration(seconds: 10),
                          );
                        },
                      ),
                      const SizedBox(width: 22),
                      StageCircleButton(
                        icon: _isPlaying ? LucideIcons.pause : LucideIcons.play,
                        size: _isLandscape ? 58 : 52,
                        iconSize: _isLandscape ? 24 : 22,
                        onTap: () {
                          HapticFeedback.lightImpact();
                          _hostTogglePlayPause();
                        },
                      ),
                      const SizedBox(width: 22),
                      SeekCircleButton(
                        label: '+10s',
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _hostSeekTo(
                            _position + const Duration(seconds: 10),
                          );
                        },
                      ),
                    ],
                  ),
                ),

              // Floating YouTube-Live-style reaction stream
              for (final particle in _particles)
                Positioned(
                  right: 54,
                  bottom: 42,
                  child: _FloatingEmojiBurst(
                    key: ValueKey<int>(particle.id),
                    particle: particle,
                    onDone: () => _removeParticle(particle.id),
                  ),
                ),

              // Bottom clock & scrubber
              if (_controlsVisible && !_isScreenLocked)
                Positioned(
                  left: _isLandscape ? 20 : 12,
                  right: _isLandscape ? 20 : 12,
                  bottom: _isLandscape ? 16 : 8,
                  child: SafeArea(
                    top: false,
                    bottom: _isLandscape,
                    child: ValueListenableBuilder<int>(
                      valueListenable: _clockTick,
                      builder: (context, _, _) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Text(
                                  _formatClock(_position),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  ' / ${_formatClock(_duration)}',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.68),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const Spacer(),
                                if (_isLandscape) ...[
                                  StageCircleButton(
                                    icon: LucideIcons.lock_open,
                                    size: 32,
                                    iconSize: 14,
                                    onTap: _toggleScreenLock,
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                StageCircleButton(
                                  icon: _isLandscape
                                      ? LucideIcons.minimize_2
                                      : LucideIcons.maximize_2,
                                  size: _isLandscape ? 32 : 28,
                                  iconSize: _isLandscape ? 14 : 13,
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    _toggleFullscreen();
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            PlayerScrubberBar(
                              position: _position,
                              buffered: _buffered,
                              duration: _duration,
                              introSkip: null,
                              endingSkip: null,
                              onSeek: (target) {
                                if (isHost) {
                                  _hostSeekTo(target);
                                } else {
                                  _showHostOnlyToast();
                                }
                              },
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              if (_isScreenLocked)
                Positioned.fill(
                  child: PlayerScreenLockOverlay(
                    showPrompt: _showUnlockPrompt,
                    onTapStage: _onTapLockedStage,
                    onUnlock: _toggleScreenLock,
                  ),
                ),
            ],
          ),
        );
      },
    );

    final readyForPip = _dragToPipOffset >= 96.0;

    return PopScope(
      canPop: !_isLandscape,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isLandscape) {
          _toggleFullscreen();
        }
      },
      child: Scaffold(
        backgroundColor: _isLandscape ? Colors.black : LeviathanColors.obsidian,
        body: _isLandscape
            ? stageContent
            : Transform.translate(
                offset: Offset(0, _dragToPipOffset * 0.45),
                child: Stack(
                  children: [
                    Column(
                      children: [
                        Container(
                          color: Colors.black,
                          padding: EdgeInsets.only(top: topInset),
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: stageContent,
                          ),
                        ),

          // Auto-collapse Room Header while keyboard is open; drag down to enter Floating PiP
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragUpdate: (details) {
              final next = (_dragToPipOffset + (details.primaryDelta ?? 0.0))
                  .clamp(0.0, 180.0);
              if (next != _dragToPipOffset) {
                setState(() => _dragToPipOffset = next);
              }
            },
            onVerticalDragEnd: (_) {
              final shouldPip = _dragToPipOffset >= 96.0;
              setState(() => _dragToPipOffset = 0.0);
              if (shouldPip) {
                _enterFloatingPip();
              }
            },
            onVerticalDragCancel: () {
              if (_dragToPipOffset != 0.0) {
                setState(() => _dragToPipOffset = 0.0);
              }
            },
            child: AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: keyboardOpen
                ? const SizedBox.shrink()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.args.animeTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: LeviathanColors.textPrimary,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    isHost
                                        ? '${widget.args.roomCode} · ${widget.args.privacy == NobarRoomPrivacy.privateCode ? 'Privat' : 'Publik'} · ${participants.length} menonton'
                                        : '${widget.args.roomCode} · ${_connPhase == NobarConnectionPhase.connected ? 'Tersinkron' : 'Menyambung'}${_rttMs != null ? ' · $_rttMs ms' : ''} · ${participants.length} menonton',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: LeviathanColors.textMuted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            GestureDetector(
                              onTap: () {
                                HapticFeedback.lightImpact();
                                if (isHost) {
                                  Clipboard.setData(
                                    ClipboardData(text: widget.args.roomCode),
                                  );
                                  showLeviathanToast(
                                    context,
                                    message:
                                        'Kode ${widget.args.roomCode} disalin untuk dibagikan',
                                    icon: LucideIcons.share_2,
                                    tone: LeviathanToastTone.success,
                                  );
                                } else {
                                  Navigator.of(context).maybePop();
                                }
                              },
                              child: Container(
                                height: 32,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 14),
                                decoration: BoxDecoration(
                                  color: isHost
                                      ? const Color(0xFF1C2233)
                                      : const Color(0xFF22293D),
                                  borderRadius: BorderRadius.circular(999),
                                  border: isHost
                                      ? Border.all(
                                          color: Colors.white
                                              .withValues(alpha: 0.10),
                                        )
                                      : null,
                                ),
                                child: Center(
                                  child: Text(
                                    isHost ? 'Undang' : 'Keluar',
                                    style: TextStyle(
                                      color: isHost
                                          ? Colors.white
                                          : LeviathanColors.dangerText,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        height: 1,
                        color: Colors.white.withValues(alpha: 0.06),
                      ),
                    ],
                  ),
          ),
          ),

          // Smooth Sliding Segmented Tabs
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              keyboardOpen ? 8 : 14,
              20,
              keyboardOpen ? 6 : 10,
            ),
            child: _SlidingSegmentedTabs(
              activeIndex: _activeTab.index,
              labels: [
                'Obrolan (${_messages.where((m) => !m.isSystem).length})',
                'Peserta (${participants.length})',
                'Episode',
              ],
              onChanged: (idx) {
                HapticFeedback.selectionClick();
                setState(() => _activeTab = _NobarTab.values[idx]);
              },
            ),
          ),

          // Animated Tab Switcher (top-aligned so short tabs never float in the middle)
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (currentChild, previousChildren) {
                return Stack(
                  alignment: Alignment.topCenter,
                  children: <Widget>[
                    ...previousChildren,
                    if (currentChild != null) currentChild,
                  ],
                );
              },
              transitionBuilder: (child, animation) {
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0.03, 0),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                );
              },
              child: switch (_activeTab) {
                _NobarTab.chat => ListView.separated(
                    key: const ValueKey<String>('nobar_tab_chat'),
                    controller: _chatScrollCtrl,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    itemCount:
                        _messages.length + (_typingUserName != null ? 1 : 0),
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, i) {
                      if (i == _messages.length && _typingUserName != null) {
                        return _TypingIndicatorRow(name: _typingUserName!);
                      }
                      final msg = _messages[i];
                      return _AnimatedChatRow(
                        key: ValueKey<String>(msg.id),
                        child: _ChatMessageRow(msg: msg),
                      );
                    },
                  ),
                _NobarTab.participants => SingleChildScrollView(
                    key: const ValueKey<String>('nobar_tab_participants'),
                    padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 24),
                    child: Container(
                      decoration: BoxDecoration(
                        color: LeviathanColors.surfaceCard,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.07),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children:
                            List<Widget>.generate(participants.length, (i) {
                          final p = participants[i];
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _ParticipantRow(participant: p),
                              if (i < participants.length - 1)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(62, 0, 16, 0),
                                  child: Container(
                                    height: 1,
                                    color:
                                        Colors.white.withValues(alpha: 0.06),
                                  ),
                                ),
                            ],
                          );
                        }),
                      ),
                    ),
                  ),
                _NobarTab.episodes => _buildEpisodesTab(isHost, bottomInset),
              },
            ),
          ),

          // Bottom Chat Composer
          if (_activeTab == _NobarTab.chat)
            Container(
              padding: EdgeInsets.fromLTRB(
                16,
                keyboardOpen ? 8 : 8,
                16,
                keyboardOpen ? 8 : (bottomInset + 10),
              ),
              decoration: BoxDecoration(
                color: const Color(0xFF0C0F17),
                border: Border(
                  top: BorderSide(
                    color: Colors.white.withValues(alpha: 0.07),
                  ),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: keyboardOpen
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                for (final emoji in const [
                                  '🔥',
                                  '😂',
                                  '😮',
                                  '👏',
                                  '❤️',
                                ])
                                  GestureDetector(
                                    onTap: () => _spawnReaction(emoji),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      child: Text(
                                        emoji,
                                        style: const TextStyle(fontSize: 18),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _chatCtrl,
                          onChanged: _onChatTextChanged,
                          onSubmitted: (_) => _sendMessage(),
                          style: const TextStyle(
                            color: LeviathanColors.textPrimary,
                            fontSize: 13.5,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Tulis pesan ke room...',
                            hintStyle: const TextStyle(
                              color: LeviathanColors.textMuted,
                              fontSize: 13,
                            ),
                            filled: true,
                            fillColor: LeviathanColors.surfaceCard,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: BorderSide(
                                color: Colors.white.withValues(alpha: 0.09),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: BorderSide(
                                color: Colors.white.withValues(alpha: 0.09),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: const BorderSide(
                                color: LeviathanColors.accentPurple,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: _sendMessage,
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: const BoxDecoration(
                            color: LeviathanColors.primaryPurple,
                            shape: BoxShape.circle,
                          ),
                          child: const Center(
                            child: Icon(
                              LucideIcons.send,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
      if (_dragToPipOffset > 12)
        Positioned(
          top: topInset + 10,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: readyForPip
                      ? LeviathanColors.primaryPurple.withValues(alpha: 0.92)
                      : const Color(0xD9101420),
                  borderRadius: BorderRadius.circular(9999),
                  border: Border.all(
                    color: Colors.white.withValues(
                      alpha: readyForPip ? 0.30 : 0.16,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      readyForPip
                          ? LucideIcons.picture_in_picture_2
                          : LucideIcons.chevron_down,
                      size: 14,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      readyForPip
                          ? 'Lepas untuk Mode Popup'
                          : 'Tarik ke bawah untuk Mode Popup',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
      ),
      ),
      ),
    );
  }
}

class _SlidingSegmentedTabs extends StatelessWidget {
  const _SlidingSegmentedTabs({
    required this.activeIndex,
    required this.labels,
    required this.onChanged,
  });

  final int activeIndex;
  final List<String> labels;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final alignX = labels.length <= 1
        ? 0.0
        : -1.0 + (2.0 * activeIndex / (labels.length - 1));

    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: LeviathanColors.surfaceCard,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.07),
        ),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment(alignX, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / labels.length,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: LeviathanColors.primaryPurple,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
          Row(
            children: List<Widget>.generate(labels.length, (i) {
              final active = i == activeIndex;
              return Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 180),
                      style: TextStyle(
                        color: active ? Colors.white : LeviathanColors.textMuted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                      child: Text(
                        labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _AnimatedChatRow extends StatelessWidget {
  const _AnimatedChatRow({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      builder: (context, value, childWidget) {
        return Opacity(
          opacity: value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(26 * (1.0 - value), 0),
            child: childWidget,
          ),
        );
      },
      child: child,
    );
  }
}

class _TypingIndicatorRow extends StatefulWidget {
  const _TypingIndicatorRow({required this.name});

  final String name;

  @override
  State<_TypingIndicatorRow> createState() => _TypingIndicatorRowState();
}

class _TypingIndicatorRowState extends State<_TypingIndicatorRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List<Widget>.generate(3, (idx) {
                    final phase = (_ctrl.value - idx * 0.18) % 1.0;
                    final bounce = math.sin(phase * math.pi).clamp(0.0, 1.0);
                    return Transform.translate(
                      offset: Offset(0, -3.5 * bounce),
                      child: Container(
                        width: 5,
                        height: 5,
                        margin: const EdgeInsets.only(right: 3),
                        decoration: BoxDecoration(
                          color: LeviathanColors.accentPurple
                              .withValues(alpha: 0.45 + 0.55 * bounce),
                          shape: BoxShape.circle,
                        ),
                      ),
                    );
                  }),
                );
              },
            ),
          ),
          const SizedBox(width: 5),
          Text(
            '${widget.name} sedang mengetik...',
            style: const TextStyle(
              color: LeviathanColors.textMuted,
              fontSize: 11.5,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingEmojiBurst extends StatefulWidget {
  const _FloatingEmojiBurst({
    super.key,
    required this.particle,
    required this.onDone,
  });

  final _FloatingEmojiParticle particle;
  final VoidCallback onDone;

  @override
  State<_FloatingEmojiBurst> createState() => _FloatingEmojiBurstState();
}

class _FloatingEmojiBurstState extends State<_FloatingEmojiBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          widget.onDone();
        }
      })
      ..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, child) {
            final t = _ctrl.value;
            final easeY = Curves.easeOutCubic.transform(t);
            final dy = -112.0 * easeY;
            final dx = widget.particle.horizontalJitter +
                math.sin(t * math.pi * 2.5 + widget.particle.swayPhase) * 10.0;
            final scale = t < 0.18
                ? 0.4 + (t / 0.18) * 0.72
                : (t < 0.35 ? 1.12 - ((t - 0.18) / 0.17) * 0.12 : 1.0);
            final opacity = t < 0.14
                ? (t / 0.14)
                : (t > 0.70 ? (1.0 - (t - 0.70) / 0.30) : 1.0);

            return Transform.translate(
              offset: Offset(dx, dy),
              child: Opacity(
                opacity: opacity.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: scale.clamp(0.4, 1.2),
                  child: child,
                ),
              ),
            );
          },
          child: Text(
            widget.particle.emoji,
            style: const TextStyle(
              fontSize: 24,
              shadows: [
                Shadow(
                  color: Color(0x88000000),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsHubRow {
  const _SettingsHubRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String value;
  final VoidCallback onTap;
}

class _SettingsCardGroup extends StatelessWidget {
  const _SettingsCardGroup({required this.rows});

  final List<_SettingsHubRow> rows;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.09),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: List<Widget>.generate(rows.length, (i) {
            final row = rows[i];
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    row.onTap();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 13,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: Icon(
                              row.icon,
                              size: 16,
                              color: LeviathanColors.accentPurple,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            row.title,
                            style: const TextStyle(
                              color: LeviathanColors.textPrimary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          row.value,
                          style: const TextStyle(
                            color: LeviathanColors.textMuted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          LucideIcons.chevron_right,
                          size: 15,
                          color: LeviathanColors.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
                if (i < rows.length - 1)
                  Divider(
                    height: 1,
                    indent: 59,
                    endIndent: 15,
                    color: Colors.white.withValues(alpha: 0.07),
                  ),
              ],
            );
          }),
        ),
      ),
    );
  }
}

class _ChatMessageRow extends StatelessWidget {
  const _ChatMessageRow({required this.msg});

  final NobarChatMessage msg;

  @override
  Widget build(BuildContext context) {
    if (msg.isSystem) {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: LeviathanColors.surfaceCard.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            msg.message,
            style: const TextStyle(
              color: LeviathanColors.textMuted,
              fontSize: 11,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: msg.isHost ? 10 : 6,
      ),
      decoration: msg.isHost
          ? BoxDecoration(
              color: LeviathanColors.surfaceCard,
              borderRadius: BorderRadius.circular(14),
            )
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: Color(msg.avatarColorValue),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                msg.initial,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      msg.senderName,
                      style: TextStyle(
                        color: msg.isHost
                            ? LeviathanColors.textPrimary
                            : LeviathanColors.textSecondary,
                        fontSize: 12.5,
                        fontWeight:
                            msg.isHost ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                    if (msg.isHost) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color:
                              LeviathanColors.primaryPurple.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'HOST',
                          style: TextStyle(
                            color: LeviathanColors.accentPurple,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    Text(
                      msg.timeLabel,
                      style: const TextStyle(
                        color: Color(0xFF6B7487),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  msg.message,
                  style: const TextStyle(
                    color: Color(0xFFE8EDF8),
                    fontSize: 13,
                    height: 1.38,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ParticipantRow extends StatelessWidget {
  const _ParticipantRow({required this.participant});

  final NobarParticipant participant;

  @override
  Widget build(BuildContext context) {
    final (dotColor, statusText, statusColor) = switch (participant.status) {
      NobarSyncStatus.activeHost => (
          LeviathanColors.successEmerald,
          'Aktif',
          LeviathanColors.textSecondary,
        ),
      NobarSyncStatus.synced => (
          LeviathanColors.successEmerald,
          'Sinkron',
          LeviathanColors.textMuted,
        ),
      NobarSyncStatus.buffering => (
          LeviathanColors.warningAmber,
          'Buffering',
          LeviathanColors.warningAmber,
        ),
    };

    return SizedBox(
      height: 60,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: Color(participant.avatarColorValue),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(
                  participant.initial,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    participant.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: LeviathanColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    participant.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: participant.isHost
                          ? LeviathanColors.accentPurple
                          : LeviathanColors.textMuted,
                      fontSize: 11.5,
                      fontWeight:
                          participant.isHost ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  statusText,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
