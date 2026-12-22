import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import '../../../core/security/network_security_guard.dart';
import '../../player/models/stream_models.dart';
import '../models/nobar_models.dart';
import 'nobar_socket_client.dart';

/// One owner for the socket and decoder across fullscreen and floating PiP.
class NobarPlayback extends ChangeNotifier with WidgetsBindingObserver {
  NobarPlayback({
    required this.socket,
    required NobarRole initialRole,
    required this.episode,
    required this.hostName,
    required this.loadStream,
    this.createVideo,
    Duration Function()? now,
  }) : isHost = initialRole == NobarRole.host,
       _playing = initialRole == NobarRole.host {
    final clock = Stopwatch()..start();
    _now = now ?? () => clock.elapsed;
    _sub = socket.events.listen(_receive);
    WidgetsBinding.instance.addObserver(this);
  }

  final NobarSocketClient socket;
  final Future<EpisodeStreamData> Function(int) loadStream;
  final VideoPlayerController Function(Uri, Map<String, String>)? createVideo;
  late final StreamSubscription<NobarSocketEvent> _sub;
  late final Duration Function() _now;
  void Function(NobarSocketEvent)? onEvent;
  NobarConnectionPhase phase = NobarConnectionPhase.connecting;
  final messages = <NobarChatMessage>[];
  List<NobarParticipant> participants = const [];
  String hostName;
  String _you = '';
  bool isHost;
  bool _confirmed = false;
  bool _closed = false;
  int episode;
  int _loadId = 0;
  int _revision = 0;
  Duration _position = Duration.zero;
  Duration? _received;
  bool _playing;
  bool _togglePending = false;
  double _effectiveSpeed = 1;
  double speed = 1;
  bool loading = false;
  String? error;
  VideoPlayerController? controller;
  VideoPlayerController? _syncing;
  EpisodeStreamData? stream;
  String quality = '720p';

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _closed) return;
    socket.ensureConnected();
    final vc = controller;
    if (!isHost && _confirmed && vc != null && _syncing != vc) {
      unawaited(_sync(vc));
    }
  }

  void _receive(NobarSocketEvent event) {
    if (_closed) return;
    switch (event) {
      case NobarPhaseEvent():
        phase = event.phase;
        if (phase != NobarConnectionPhase.connected) _confirmed = false;
      case NobarRoomStateEvent():
        final room = event.room;
        final restore = _you.isEmpty && room.positionMs > 0;
        final wasHost = isHost;
        final announce = !_confirmed || !wasHost;
        phase = NobarConnectionPhase.connected;
        _confirmed = true;
        _you = event.youSub;
        isHost = event.isHost;
        hostName = room.hostName;
        participants = event.participants;
        messages
          ..clear()
          ..addAll(event.messages);
        if (!isHost || !wasHost || restore || room.episodeNumber != episode) {
          _remote(
            room.episodeNumber,
            room.positionMs,
            room.isPlaying,
            room.speed,
          );
        } else if (announce) {
          _publish();
        }
      case NobarSyncEvent():
        if (isHost) return;
        _remote(
          event.episodeNumber,
          event.positionMs,
          event.isPlaying,
          event.speed,
        );
      case NobarHostTransferredEvent():
        isHost = _you.isNotEmpty && event.hostSub == _you;
        hostName = event.hostName;
        if (event.systemMessage != null) _append(event.systemMessage!);
      case NobarParticipantsEvent():
        participants = event.participants;
      case NobarChatEvent():
        _append(event.message);
      default:
        onEvent?.call(event);
        return;
    }
    notifyListeners();
    onEvent?.call(event);
  }

  void _append(NobarChatMessage message) {
    if (messages.any((m) => m.id == message.id)) return;
    messages.add(message);
    if (messages.length > 80) messages.removeAt(0);
  }

  int _anchor(
    Duration position,
    bool playing,
    double rate, {
    bool project = true,
  }) {
    _position = position;
    _playing = playing;
    _effectiveSpeed = rate;
    _received = playing && project ? _now() : null;
    return ++_revision;
  }

  void _remote(int ep, int ms, bool playing, double rate) {
    _togglePending = false;
    speed = rate;
    _anchor(Duration(milliseconds: ms), playing, rate);
    if (ep != episode) {
      episode = ep;
      unawaited(_load());
    } else {
      final vc = controller;
      if (vc != null && _syncing != vc) unawaited(_sync(vc));
    }
  }

  Future<void> _sync(VideoPlayerController vc) async {
    _syncing = vc;
    try {
      int applied;
      do {
        applied = await _align(vc, () => controller == vc);
      } while (controller == vc && applied != _revision);
      if (controller == vc && isHost) _publish();
    } catch (_) {
      if (controller == vc && !_closed) {
        error = 'Pemutar mengalami gangguan. Ketuk untuk memuat ulang.';
        notifyListeners();
      }
    } finally {
      if (_syncing == vc) _syncing = null;
    }
  }

  Future<int> _align(VideoPlayerController vc, bool Function() current) async {
    final revision = _revision;
    final duration = vc.value.duration;
    final limit = duration > const Duration(seconds: 5)
        ? duration - const Duration(seconds: 2)
        : duration;
    // Server positions already include elapsed time up to the snapshot.
    final elapsed = _received == null ? Duration.zero : _now() - _received!;
    final target = _position + elapsed * _effectiveSpeed;
    final seek = target > limit && limit > Duration.zero ? limit : target;
    if (vc.value.position != seek) await vc.seekTo(seek);
    if (!current() || revision != _revision) return revision;
    if (vc.value.playbackSpeed != _effectiveSpeed) {
      await vc.setPlaybackSpeed(_effectiveSpeed);
    }
    if (!current() || revision != _revision) return revision;
    final play = _playing && !NetworkSecurityService.liveStatus.value.isBlocked;
    if (play && !vc.value.isPlaying) {
      await vc.play();
    } else if (!play && vc.value.isPlaying) {
      await vc.pause();
    }
    return revision;
  }

  Future<void> reload({String? quality}) {
    final value = controller?.value;
    if (value != null && _syncing == null) {
      _anchor(value.position, value.isPlaying, value.playbackSpeed);
    }
    return _load(swap: quality);
  }

  Future<void> _load({String? swap}) async {
    final id = ++_loadId;
    bool current() => !_closed && id == _loadId;
    if (!current()) return;
    final old = controller;
    final initialRevision = _revision;
    if (swap == null) {
      controller = null;
      stream = null;
    }
    loading = true;
    error = null;
    notifyListeners();
    if (swap == null && old != null) unawaited(old.dispose());
    socket.sendStatus(status: 'buffering', quality: swap ?? quality);
    VideoPlayerController? pending;
    var failure =
        'Gagal memuat stream video. Ketuk Muat Ulang untuk mencoba lagi.';
    try {
      final data = stream ?? await loadStream(episode);
      if (!current()) return;
      final direct = data.servers.where(
        (s) => s.isDirectVideo && s.url.trim().isNotEmpty,
      );
      if (direct.isEmpty) {
        error = 'Stream direct belum tersedia untuk episode ini.';
        return;
      }
      final picked =
          direct.where((s) => s.quality == (swap ?? quality)).firstOrNull ??
          direct.first;
      final uri = Uri.tryParse(picked.url.trim());
      if (!StreamUrlSecurity.isSafeExternalMediaUri(uri) ||
          StreamUrlSecurity.isDisallowedPayloadUri(uri!)) {
        error = 'Tautan stream tidak valid.';
        return;
      }
      failure = 'Gagal memulai pemutar video.';
      final vc =
          createVideo?.call(uri, picked.headers) ??
          VideoPlayerController.networkUrl(
            uri,
            httpHeaders: picked.headers,
            viewType: VideoViewType.platformView,
          );
      pending = vc;
      await vc.initialize().timeout(const Duration(seconds: 12));
      if (!current()) return;
      if (swap != null &&
          old != null &&
          _syncing == null &&
          (!isHost || initialRevision == _revision)) {
        _anchor(
          old.value.position,
          old.value.isPlaying,
          old.value.playbackSpeed,
        );
      }
      int applied;
      do {
        applied = await _align(vc, current);
        if (!current()) return;
      } while (applied != _revision);
      controller = vc;
      pending = null;
      quality = picked.quality;
      stream = data;
      socket.sendStatus(status: 'synced', quality: quality);
      _publish();
    } catch (_) {
      if (current()) error = failure;
    } finally {
      if (pending != null) unawaited(pending.dispose());
      if (current()) {
        loading = false;
        notifyListeners();
        if (swap != null && old != null && old != controller) {
          unawaited(old.dispose());
        }
      }
    }
  }

  void _publish({String? action}) {
    final value = controller?.value;
    if (_closed ||
        !_confirmed ||
        !isHost ||
        value == null ||
        !value.isInitialized) {
      return;
    }
    if (_togglePending && action != null) {
      action = _playing ? 'play' : 'pause';
    }
    _togglePending = false;
    socket.sendSync(
      action: action ?? (value.isPlaying ? 'play' : 'pause'),
      positionMs: value.position.inMilliseconds,
      durationMs: value.duration.inMilliseconds,
      speed: value.playbackSpeed,
      episodeNumber: episode,
    );
  }

  Future<void> seek(Duration target) async {
    final vc = controller;
    if (!isHost || vc == null) return;
    final revision = _anchor(
      target,
      _togglePending ? _playing : vc.value.isPlaying,
      vc.value.playbackSpeed,
    );
    await vc.seekTo(target);
    if (controller == vc && revision == _revision) _publish(action: 'seek');
  }

  Future<void> setSpeed(double rate, {bool temporary = false}) async {
    final vc = controller;
    if (!isHost || vc == null) return;
    final revision = _anchor(
      vc.value.position,
      _togglePending ? _playing : vc.value.isPlaying,
      rate,
    );
    final change = vc.setPlaybackSpeed(rate);
    if (!temporary && speed != rate) {
      speed = rate;
      notifyListeners();
    }
    await change;
    if (controller == vc && revision == _revision) _publish(action: 'speed');
  }

  Future<void> toggle() async {
    final vc = controller;
    if (!isHost ||
        vc == null ||
        NetworkSecurityService.liveStatus.value.isBlocked) {
      return;
    }
    final play = !vc.value.isPlaying;
    _togglePending = true;
    final revision = _anchor(vc.value.position, play, vc.value.playbackSpeed);
    if (play) {
      await vc.play();
    } else {
      await vc.pause();
    }
    if (controller == vc && revision == _revision) _publish();
  }

  void changeEpisode(int next) {
    if (!isHost || !_confirmed || next == episode) return;
    episode = next;
    _anchor(Duration.zero, true, speed, project: false);
    socket.sendSync(
      action: 'episode',
      positionMs: 0,
      speed: speed,
      episodeNumber: next,
    );
    unawaited(_load());
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    WidgetsBinding.instance.removeObserver(this);
    onEvent = null;
    _sub.cancel();
    socket.dispose();
    final vc = controller;
    controller = null;
    if (vc != null) unawaited(vc.dispose());
    super.dispose();
  }
}
