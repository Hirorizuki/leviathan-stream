import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../core/models/anime_detail_models.dart';
import '../../core/services/device_controls_service.dart';
import '../../core/theme/leviathan_colors.dart';
import '../../core/widgets/leviathan_toast.dart';
import '../home/providers/home_providers.dart';
import '../player/models/stream_models.dart';
import 'nobar_repository.dart';
import 'nobar_room_panel.dart';
import 'nobar_ui.dart';
import '../player/widgets/reaction_trail.dart';
import '../community/data/title_service.dart';
import '../player/widgets/subtitle_overlay.dart';

const _rates = [1.0, 1.25, 1.5, 2.0];

/// Build debug/beta: nobar tidak mengambil audio focus, supaya dua aplikasi
/// di satu HP bisa dites bersamaan. Build public tetap perilaku default.
const _mixAudioForTest =
    kDebugMode || String.fromEnvironment('RELEASE_CHANNEL') == 'beta';

class NobarRoomScreen extends ConsumerStatefulWidget {
  const NobarRoomScreen({super.key, required this.code});
  final String code;
  @override
  ConsumerState<NobarRoomScreen> createState() => _NobarRoomScreenState();
}

class _NobarRoomScreenState extends ConsumerState<NobarRoomScreen>
    with WidgetsBindingObserver {
  final _repo = NobarRepository.instance;
  final _rnd = math.Random();
  final _eventCtl = StreamController<NobarEvent>.broadcast();
  final List<NobarEmojiParticle> _particles = [];

  bool _controls = false, _synced = true;
  Timer? _hideTimer, _retryTimer, _syncTimer, _bufferTimer, _alignTimer;
  int _driftMs = 0, _leadMs = 800;
  String _titleEpisode = '';
  double _titleSeconds = 0;
  bool _titleDone = false;
  DateTime? _titleTriedAt;
  bool _correcting = false, _measureSeek = false;
  // Audio focus: video dihentikan dari luar (YouTube, musik, telepon).
  bool _wasPlaying = false, _interrupted = false;
  int _stoppedTicks = 0;
  StreamSubscription<NobarRoom?>? _sub;
  StreamSubscription<NobarEvent>? _evSub;
  NobarRoom? _room;
  VideoPlayerController? _video;
  List<StreamServerOption> _sources = const [];
  List<SubtitleTrack> _subtitles = const [];
  StreamServerOption? _source;
  Duration _clockOffset = Duration.zero;
  String _loadedEpisode = '';
  String? _error;
  String _conn = 'connecting';
  String _lastStatus = '';
  double? _drag;
  int _ticks = 0, _loadToken = 0, _particleSeq = 0, _retry = 0;
  bool _closed = false, _full = false, _syncing = false, _sentBuffering = false;
  DateTime _lastAction = DateTime(0), _lastSeek = DateTime(0);

  // Anchor sinkron: posisi + waktu server + status. Diisi dari event
  // (sumber tercepat) atau dokumen room (untuk penonton yang baru masuk).
  double _apos = 0;
  DateTime? _aat;
  bool _aplaying = false, _abuf = false;
  double _aspeed = 1;

  bool get _isHost => _room?.hostId == _repo.user.uid;
  bool get _canControl => _isHost || (_room?.allowControl ?? false);
  DateTime get _now => DateTime.now().add(_clockOffset);
  bool get _ready => _video?.value.isInitialized ?? false;

  /// Posisi yang seharusnya diputar saat ini menurut anchor terakhir.
  Duration get _target {
    var s = _apos;
    if (_aplaying && !_abuf && _aat != null) {
      s += _now.difference(_aat!).inMilliseconds / 1000;
    }
    return Duration(milliseconds: (s.clamp(0, 86400) * 1000).round());
  }

  void _setAnchor({
    required double pos,
    DateTime? at,
    required bool playing,
    required bool buffering,
    double? speed,
    bool force = false,
  }) {
    final t = at ?? _now;
    // Abaikan data yang lebih lama dari anchor yang sudah dipakai,
    // kecuali aksi lokal sendiri (force) yang harus langsung berlaku.
    if (!force && _aat != null && t.isBefore(_aat!)) return;
    _apos = pos;
    _aat = t;
    _aplaying = playing;
    _abuf = buffering;
    if (speed != null) _aspeed = speed;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listenRoom();
    _listenEvents();
    unawaited(_ping());
    _syncTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    _startAlign();
  }

  void _startAlign() {
    _alignTimer?.cancel();
    _alignTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_sync()),
    );
  }

  void _listenRoom() {
    _sub?.cancel();
    _sub = _repo.watchRoom(widget.code).listen(
      (room) {
        _retry = 0;
        if (_conn != 'ok' && mounted) setState(() => _conn = 'ok');
        _onRoom(room);
      },
      onError: (Object _) => _scheduleRetry(),
    );
  }

  void _listenEvents() {
    _evSub?.cancel();
    _evSub = _repo
        .watchEvents(widget.code)
        .listen(_onEvent, onError: (Object _) => _scheduleRetry());
  }

  /// Jeda sambung ulang bertambah: 2, 4, 8, 16, lalu maks 30 detik.
  void _scheduleRetry() {
    if (!mounted || _closed) return;
    _retryTimer?.cancel();
    _retry++;
    final secs = math.min(30, 1 << math.min(_retry, 5));
    if (_conn != 'reconnecting') setState(() => _conn = 'reconnecting');
    _retryTimer = Timer(Duration(seconds: secs), () {
      if (!mounted || _closed) return;
      _listenRoom();
      _listenEvents();
    });
  }

  Future<void> _ping() async {
    try {
      final offset = await _repo.ping(widget.code);
      if (offset != null) _clockOffset = offset;
      unawaited(
        _repo
            .setStatus(
              widget.code,
              _lastStatus.isEmpty ? 'synced' : _lastStatus,
              latencyMs: _repo.latencyMs,
            )
            .catchError((_) {}),
      );
    } catch (_) {}
  }

  void _onRoom(NobarRoom? room) {
    if (!mounted || _closed) return;
    if (room == null) {
      _closed = true;
      _video?.pause();
      showLeviathanToast(
        context,
        message: 'Host sudah menutup room.',
        icon: LucideIcons.circle_alert,
        tone: LeviathanToastTone.warning,
      );
      // Tutup sheet/dialog yang mungkin terbuka di atas room, lalu room-nya.
      final nav = Navigator.of(context);
      final route = ModalRoute.of(context)!;
      nav.popUntil((r) => r == route);
      nav.pop();
      return;
    }
    setState(() => _room = room);
    _setAnchor(
      pos: room.position,
      at: room.updatedAt,
      playing: room.playing,
      buffering: room.buffering,
      speed: room.speed,
    );
    if (room.episodeId != _loadedEpisode) {
      unawaited(_loadEpisode(room));
    } else {
      unawaited(_sync());
    }
  }

  /// Event dari peserta lain. Play/pause/seek/speed langsung diterapkan
  /// memakai waktu event, tanpa menunggu dokumen room.
  void _onEvent(NobarEvent e) {
    if (!mounted || _closed) return;
    if (!_eventCtl.isClosed) _eventCtl.add(e);
    if (e.uid == _repo.user.uid) {
      // Reaksi sendiri juga disimpan sebagai jejak episode.
      if (e.type == 'reaction' && _ready) {
        unawaited(
          addTrailMark(
            _loadedEpisode,
            _video!.value.position.inSeconds,
            e.value,
          ),
        );
      }
      return; // aksi lain sudah diterapkan saat menekan
    }
    switch (e.type) {
      case 'play':
      case 'pause':
      case 'seek':
      case 'speed':
        final playing = e.type == 'play'
            ? true
            : e.type == 'pause'
            ? false
            : _aplaying;
        _setAnchor(
          pos: e.position,
          at: e.at ?? _now,
          playing: playing,
          buffering: false,
          speed: e.type == 'speed' ? e.speed : null,
        );
        // Kontrol dari peserta lain: host juga harus ikut pindah posisi.
        if (_isHost && e.type != 'speed' && _ready) {
          final p = Duration(milliseconds: (e.position * 1000).round());
          if ((_video!.value.position - p).inMilliseconds.abs() > 1500) {
            _lastAction = DateTime.now();
            unawaited(_video!.seekTo(p));
          }
        }
        unawaited(_sync());
      case 'host':
        showLeviathanToast(
          context,
          message: '${e.name} sekarang jadi host',
          icon: LucideIcons.crown,
          tone: LeviathanToastTone.accent,
        );
        setState(() {});
    }
  }

  void _onTick() {
    _trackTitle();
    final r = _room;
    if (r == null || _closed) return;
    _ticks++;
    // Heartbeat tiap 15 detik (host) atau 30 detik (penonton).
    if (_isHost && _ticks % 15 == 0) {
      unawaited(_hostBeat());
    } else if (!_isHost && _ticks % 30 == 0) {
      unawaited(_ping());
    }
    // Host adalah acuan: kirim posisi aslinya tiap 5 detik.
    final v = _video?.value;
    if (_isHost &&
        _aplaying &&
        v != null &&
        v.isPlaying &&
        !v.isBuffering &&
        DateTime.now().difference(_lastAction).inSeconds >= 5) {
      _lastAction = DateTime.now();
      _sentBuffering = false;
      unawaited(
        _repo.update(widget.code, _anchor(true, v.position)).catchError((_) {}),
      );
    }
    final drift = _isHost || !_ready || !_aplaying
        ? 0
        : (_target - _video!.value.position).inMilliseconds;
    final synced = drift.abs() < 700;
    if ((synced != _synced || (_mixAudioForTest && drift != _driftMs)) &&
        mounted) {
      setState(() {
        _synced = synced;
        _driftMs = drift;
      });
    }
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    _hideTimer?.cancel();
    if (_controls) {
      _hideTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && _drag == null) setState(() => _controls = false);
      });
    }
  }

  Future<void> _hostBeat() async {
    try {
      await _ping();
      final data = <String, dynamic>{
        'hostSeen': FieldValue.serverTimestamp(),
        'viewers': await _repo.activeMembers(widget.code, _now),
      };
      await _repo.update(widget.code, data);
    } catch (_) {}
  }

  /// Posisi saat tulisan tiba di server: ditambah perkiraan waktu unggah
  /// (setengah round-trip terakhir, maks 500 ms).
  double _sentPosition(bool playing, Duration pos) {
    final up = playing ? math.min(_repo.latencyMs ?? 0, 1000) / 2 : 0;
    return (pos.inMilliseconds + up * _aspeed) / 1000;
  }

  Map<String, dynamic> _anchor(bool playing, Duration pos) => {
    'playing': playing,
    'position': _sentPosition(playing, pos),
    'speed': _aspeed,
    'updatedAt': FieldValue.serverTimestamp(),
    'updatedBy': _repo.user.uid,
    'buffering': false,
  };

  /// Penonton mengejar anchor: lompat jika tertinggal jauh, selain itu
  /// atur kecepatan sedikit (align) supaya tidak terlihat patah-patah.
  Future<void> _sync() async {
    final r = _room, c = _video;
    if (_syncing || r == null || c == null || !c.value.isInitialized) return;
    _syncing = true;
    try {
      // Posisi segar dari player, bukan nilai cache.
      final position = await c.position ?? c.value.position;
      if (!mounted || c != _video) return;
      final target = _target;
      var play = _aplaying && target < c.value.duration;
      var rate = _aspeed;
      if (!_isHost) {
        play = play && !_abuf && r.aliveAt(_now);
        final behind = (target - position).inMilliseconds;
        final sinceSeek = DateTime.now().difference(_lastSeek).inMilliseconds;
        // Ukur hasil lompatan terakhir, lalu sesuaikan bonusnya untuk HP ini.
        if (_measureSeek && play && !c.value.isBuffering && sinceSeek > 2000) {
          _leadMs = (_leadMs + behind * 0.6).round().clamp(0, 4000);
          _measureSeek = false;
        }
        if (behind.abs() > (play ? 1200 : 300) &&
            !c.value.isBuffering &&
            sinceSeek >= 4000) {
          _lastSeek = DateTime.now();
          _measureSeek = play;
          _correcting = false;
          await c.seekTo(target + Duration(milliseconds: play ? _leadMs : 0));
        } else if (play) {
          // Mulai koreksi di atas 200 ms, berhenti di bawah 60 ms.
          if (behind.abs() > 200) _correcting = true;
          if (behind.abs() < 60) _correcting = false;
          if (_correcting) {
            final step = (behind / 4000).clamp(-0.12, 0.12);
            rate = _aspeed * (1 + (step * 50).round() / 50);
          }
        }
      }
      if (c != _video) return;
      if ((c.value.playbackSpeed - rate).abs() > 0.001) {
        await c.setPlaybackSpeed(rate);
      }
      final v = c.value;
      if (!play) {
        _wasPlaying = false;
        _stoppedTicks = 0;
        if (_interrupted && mounted) setState(() => _interrupted = false);
        if (v.isPlaying) await c.pause();
      } else if (v.isPlaying) {
        // Termasuk bila player lanjut sendiri setelah gangguan singkat.
        _wasPlaying = true;
        _stoppedTicks = 0;
        if (_interrupted && mounted) setState(() => _interrupted = false);
      } else if (_wasPlaying && !v.isBuffering && !v.isCompleted) {
        // Berhenti bukan karena kita. Tunggu 3 pengecekan (1,5 detik) agar
        // jeda sesaat tidak dianggap gangguan, dan jangan paksa play().
        if (++_stoppedTicks >= 3 && !_interrupted && mounted) {
          setState(() => _interrupted = true);
          // Host terhenti berarti seluruh room ikut jeda.
          if (_isHost) {
            unawaited(_control(false, position, type: 'pause'));
          }
        }
      } else if (!_interrupted) {
        await c.play();
      }
      _reportStatus(c.value.isBuffering ? 'buffering' : 'synced');
    } finally {
      _syncing = false;
    }
  }

  /// Pengguna memilih lanjut: ambil lagi audio focus, lalu susul posisi.
  void _resumeAfterInterrupt() {
    setState(() => _interrupted = false);
    _wasPlaying = false;
    _stoppedTicks = 0;
    _lastSeek = DateTime(0);
    unawaited(_sync());
  }

  /// Nobar juga dihitung untuk title (dipanggil tiap detik). Hitungan khusus
  /// nobar hanya bila ada minimal 2 peserta.
  void _trackTitle() {
    final r = _room, c = _video;
    if (r == null || c == null || !c.value.isInitialized) return;
    if (_titleEpisode != r.episodeId) {
      _titleEpisode = r.episodeId;
      _titleSeconds = 0;
      _titleDone = false;
      _titleTriedAt = null;
    }
    final v = c.value;
    if (_loadedEpisode != r.episodeId) return;
    if (v.isPlaying && !v.isBuffering) _titleSeconds += v.playbackSpeed;
    if (_titleDone ||
        !TitleService.reached(v.position, v.duration, _titleSeconds.round())) {
      return;
    }
    final tried = _titleTriedAt;
    if (tried != null && DateTime.now().difference(tried).inSeconds < 30) {
      return;
    }
    _titleTriedAt = DateTime.now();
    unawaited(_countTitle(r));
  }

  Future<void> _countTitle(NobarRoom r) async {
    try {
      final detail = await ref
          .read(leviathanRepositoryProvider)
          .fetchAnimeDetail(r.animeId);
      final ok = await TitleService.countFromDetail(
        detail,
        r.episode,
        nobar: r.viewers >= 2,
      );
      if (ok && _titleEpisode == r.episodeId) _titleDone = true;
    } catch (e) {
      debugPrint('[title] nobar gagal: $e');
    }
  }

  void _reportStatus(String s) {
    if (s == _lastStatus) return;
    _lastStatus = s;
    unawaited(_repo.setStatus(widget.code, s).catchError((_) {}));
  }

  /// Host memberi tahu penonton saat videonya sedang buffering.
  void _watchHostBuffering() {
    final v = _video?.value;
    if (v == null || !_isHost || !_aplaying) return;
    if (v.isBuffering == _sentBuffering) {
      _bufferTimer?.cancel();
      _bufferTimer = null;
      return;
    }
    // Lambat mengumumkan buffering, cepat mengumumkan sudah lancar.
    final wait = v.isBuffering ? 1200 : 100;
    _bufferTimer ??= Timer(Duration(milliseconds: wait), () {
      _bufferTimer = null;
      final now = _video?.value;
      if (!mounted || _closed || now == null || !_aplaying) return;
      _sentBuffering = now.isBuffering;
      unawaited(
        _repo
            .update(widget.code, {
              ..._anchor(true, now.position),
              'buffering': _sentBuffering,
            })
            .catchError((_) {}),
      );
    });
  }

  /// Memuat stream episode, lalu mencoba sumber satu per satu sampai ada
  /// yang bisa diputar (kualitas 480p diprioritaskan), seperti fallback
  /// mirror di player biasa.
  Future<void> _loadEpisode(NobarRoom room) async {
    _loadedEpisode = room.episodeId;
    final token = ++_loadToken;
    final previous = _video;
    setState(() {
      _video = null;
      _error = null;
      _sources = const [];
      _subtitles = const [];
    });
    await previous?.dispose();
    try {
      final data = await ref
          .read(leviathanRepositoryProvider)
          .fetchEpisodeStream(
            room.episodeId,
            fallbackTitle: room.title,
            fallbackEpisodeNumber: room.episode,
          );
      if (!mounted || token != _loadToken) return;
      _subtitles = data.subtitles;
      _sources = data.isDemoFallback
          ? const []
          : data.servers
                .where((s) => s.isDirectVideo && s.url.trim().isNotEmpty)
                .toList();
      if (_sources.isEmpty) {
        setState(
          () => _error =
              'Episode ini tidak punya stream MP4/HLS, jadi tidak bisa disinkronkan. Pilih episode lain.',
        );
        return;
      }
      final preferred = _sources.indexWhere((s) => s.quality == '480p');
      final ordered = [
        if (preferred >= 0) _sources[preferred],
        for (final s in _sources)
          if (preferred < 0 || s.id != _sources[preferred].id) s,
      ];
      for (final s in ordered) {
        if (!mounted || token != _loadToken) return;
        setState(() => _source = s);
        if (await _tryOpen(s, token)) return;
      }
      if (mounted && token == _loadToken) {
        setState(
          () => _error =
              'Semua sumber untuk episode ini gagal diputar. Coba lagi atau pilih kualitas lain.',
        );
      }
    } catch (e) {
      if (mounted && token == _loadToken) {
        setState(() => _error = 'Gagal memuat video: $e');
      }
    }
  }

  /// Ganti kualitas dari menu (atau dari layar error).
  Future<void> _open(StreamServerOption s) async {
    final token = ++_loadToken;
    final old = _video;
    setState(() {
      _video = null;
      _source = s;
      _error = null;
    });
    await old?.dispose();
    if (!await _tryOpen(s, token) && mounted && token == _loadToken) {
      setState(
        () => _error = 'Sumber ${s.quality} gagal diputar. Pilih kualitas lain.',
      );
    }
  }

  /// Mencoba satu sumber. Mengembalikan false bila gagal (tanpa mengubah
  /// error, supaya pemanggil yang memutuskan langkah berikutnya).
  Future<bool> _tryOpen(StreamServerOption s, int token) async {
    final uri = Uri.tryParse(s.url.trim());
    if (uri == null || uri.scheme != 'https' && uri.scheme != 'http') {
      return false;
    }
    final c = VideoPlayerController.networkUrl(
      uri,
      httpHeaders: s.headers,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: _mixAudioForTest),
      viewType: DeviceControlsService.isAndroid
          ? VideoViewType.platformView
          : VideoViewType.textureView,
    );
    try {
      await c.initialize().timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('[nobar] sumber ${s.quality} (${s.shortLabel}) gagal: $e');
      await c.dispose();
      return false;
    }
    if (!mounted || token != _loadToken) {
      await c.dispose();
      return false;
    }
    _sentBuffering = false;
    _wasPlaying = false;
    _interrupted = false;
    _stoppedTicks = 0;
    c.addListener(_watchHostBuffering);
    setState(() {
      _video = c;
      _source = s;
      _error = null;
    });
    unawaited(DeviceControlsService.setKeepScreenOn(true));
    await c.seekTo(_target);
    // Room baru / episode baru: mulai setelah video host siap.
    if (_isHost && !(_room?.playing ?? false) && (_room?.position ?? 0) == 0) {
      await _control(true, Duration.zero, type: 'play');
    }
    await _sync();
    return true;
  }

  /// Aksi play/pause/geser dari pengguna yang berhak. Anchor lokal langsung
  /// diperbarui, lalu dokumen room dan event dikirim ke peserta lain.
  Future<void> _control(
    bool playing,
    Duration pos, {
    String type = 'seek',
  }) async {
    if (!_canControl || !_ready) return;
    _lastAction = DateTime.now();
    _sentBuffering = false;
    final max = _video!.value.duration;
    final p = pos < Duration.zero ? Duration.zero : (pos > max ? max : pos);
    _setAnchor(
      pos: p.inMilliseconds / 1000,
      at: _now,
      playing: playing,
      buffering: false,
      force: true,
    );
    try {
      _bufferTimer?.cancel();
      _bufferTimer = null;
      final video = _video!;
      if (_isHost) {
        if (!playing) await video.pause();
        if ((video.value.position - p).inMilliseconds.abs() > 1000) {
          await video.seekTo(p);
        }
        if (playing) await video.play();
      }
      await Future.wait([
        _repo.update(widget.code, _anchor(playing, p)),
        _repo.sendEvent(
          widget.code,
          type,
          position: _sentPosition(playing, p),
          speed: _aspeed,
        ),
      ]);
    } catch (e) {
      if (mounted) {
        showLeviathanToast(
          context,
          message: 'Gagal: $e',
          icon: LucideIcons.circle_alert,
          tone: LeviathanToastTone.error,
        );
      }
    }
  }

  /// Host mengganti kecepatan putar (1x → 1.25x → 1.5x → 2x → 1x).
  Future<void> _cycleSpeed() async {
    if (!_isHost || !_ready) return;
    final i = _rates.indexOf(_aspeed);
    final next = _rates[(i + 1) % _rates.length];
    final pos = _video!.value.position;
    _aspeed = next;
    _setAnchor(
      pos: pos.inMilliseconds / 1000,
      at: _now,
      playing: _aplaying,
      buffering: false,
      speed: next,
      force: true,
    );
    try {
      await _video!.setPlaybackSpeed(next);
      await Future.wait([
        _repo.update(widget.code, _anchor(_aplaying, pos)),
        _repo.sendEvent(
          widget.code,
          'speed',
          position: pos.inMilliseconds / 1000,
          speed: next,
        ),
      ]);
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _playEpisode(AnimeEpisode ep) async {
    try {
      await _repo.update(widget.code, {
        'episode': ep.episodeNumber,
        'episodeId': ep.episodeId,
        ..._anchor(false, Duration.zero),
      });
    } catch (e) {
      if (mounted) {
        showLeviathanToast(
          context,
          message: 'Gagal ganti episode: $e',
          icon: LucideIcons.circle_alert,
          tone: LeviathanToastTone.error,
        );
      }
    }
  }

  void _setFull(bool full) {
    setState(() => _full = full);
    SystemChrome.setPreferredOrientations(
      full
          ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : [DeviceOrientation.portraitUp],
    );
    SystemChrome.setEnabledSystemUIMode(
      full ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  /// Reaksi emoji: partikel naik di atas video.
  void _burst(String emoji) {
    if (!mounted || _closed) return;
    setState(() {
      _particles.add(NobarEmojiParticle.random(++_particleSeq, emoji, _rnd));
      if (_particles.length > 12) _particles.removeAt(0);
    });
  }

  void _removeParticle(int id) {
    if (!mounted) return;
    setState(() => _particles.removeWhere((p) => p.id == id));
  }

  void _copyCode() {
    HapticFeedback.lightImpact();
    Clipboard.setData(ClipboardData(text: widget.code));
    showLeviathanToast(
      context,
      message: 'Kode room disalin',
      subtitle: widget.code,
      icon: LucideIcons.share_2,
      tone: LeviathanToastTone.success,
    );
  }

  Future<void> _exit() async {
    if (_isHost) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: LeviathanColors.surfaceCard,
          title: const Text('Tutup room?'),
          content: const Text('Semua penonton akan dikeluarkan.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: LeviathanColors.primaryPurple,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Tutup room'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final host = _isHost;
    _closed = true;
    final nav = Navigator.of(context);
    unawaited(
      (host ? _repo.close(widget.code) : _repo.leave(widget.code)).catchError(
        (_) {},
      ),
    );
    nav.pop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      if (_isHost && _ready) {
        unawaited(_control(false, _video!.value.position, type: 'pause'));
      }
      _syncTimer?.cancel();
      _alignTimer?.cancel();
      _wasPlaying = false; // jeda ini dari kita sendiri
      _video?.pause();
    } else if (state == AppLifecycleState.resumed) {
      // Kembali dari background: sambung ulang dan sinkronkan ulang.
      _retry = 0;
      _listenRoom();
      _listenEvents();
      _syncTimer?.cancel();
      _syncTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
      _startAlign();
      unawaited(_isHost ? _hostBeat() : _ping());
      unawaited(_sync());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _evSub?.cancel();
    _retryTimer?.cancel();
    _syncTimer?.cancel();
    _alignTimer?.cancel();
    _bufferTimer?.cancel();
    _video?.dispose();
    _hideTimer?.cancel();
    _eventCtl.close();
    unawaited(DeviceControlsService.setKeepScreenOn(false));
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  String _fmt(Duration d) => nobarFmt(d);

  Widget _player() {
    final c = _video;
    if (c == null || _error != null) return _surface();
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: c,
      builder: (_, __, ___) => _surface(),
    );
  }

  /// Video + HUD ala Omnime: pill judul, kecepatan & kualitas di atas,
  /// kontrol tengah (lompat ±10s), dan scrubber + jam di bawah.
  Widget _surface() {
    final c = _video;
    if (_error != null) {
      // Layar error tetap punya pilihan kualitas dan tombol coba lagi,
      // supaya penonton tidak terjebak.
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: LeviathanColors.textSecondary,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in _sources)
                    NobarPill(
                      label: s.quality,
                      height: 30,
                      onTap: () => _open(s),
                    ),
                  NobarPill(
                    label: 'Coba lagi',
                    active: true,
                    height: 30,
                    onTap: () {
                      final r = _room;
                      if (r == null) return;
                      _loadedEpisode = '';
                      unawaited(_loadEpisode(r));
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    if (c == null) {
      return const Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          color: LeviathanColors.accentPurple,
        ),
      );
    }
    final v = c.value;
    final max = v.duration.inMilliseconds.toDouble();
    final pos = _drag ?? v.position.inMilliseconds.toDouble();
    final playing = _aplaying;
    final ctl = _canControl;
    final pad = _full ? 18.0 : 10.0;
    final speedLabel = _aspeed == _aspeed.roundToDouble()
        ? '${_aspeed.toInt()}x'
        : '${_aspeed}x';

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: AspectRatio(
              aspectRatio: v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
              child: VideoPlayer(c),
            ),
          ),
          IgnorePointer(
            child: SubtitleOverlay(controller: c, tracks: _subtitles),
          ),
          ReactionTrail(episodeId: _loadedEpisode, controller: c),
          if (v.isBuffering)
            const Center(
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: Colors.white,
              ),
            ),
          IgnorePointer(
            ignoring: !_controls,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 180),
              opacity: _controls ? 1 : 0,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.0, 0.35, 0.65, 1.0],
                    colors: [
                      Color(0xB8000000),
                      Colors.transparent,
                      Colors.transparent,
                      Color(0xD1000000),
                    ],
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 8),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          NobarGlassCircle(
                            icon: LucideIcons.chevron_left,
                            size: 32,
                            onTap: () {
                              if (_full) {
                                _setFull(false);
                              } else {
                                _exit();
                              }
                            },
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'EP ${_room?.episode ?? 1} · ${_room?.title ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: _full ? 13.5 : 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: _isHost ? _cycleSpeed : null,
                            child: Container(
                              height: 30,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                              ),
                              decoration: BoxDecoration(
                                color: LeviathanColors.surfacePill.withValues(
                                  alpha: 0.85,
                                ),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.12),
                                ),
                              ),
                              child: Text(
                                speedLabel,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          PopupMenuButton<StreamServerOption>(
                            onSelected: _open,
                            itemBuilder: (_) => [
                              for (final s in _sources)
                                CheckedPopupMenuItem(
                                  value: s,
                                  checked: s.id == _source?.id,
                                  child: Text('${s.quality} · ${s.shortLabel}'),
                                ),
                            ],
                            child: Container(
                              height: 30,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                              ),
                              decoration: BoxDecoration(
                                color: LeviathanColors.surfacePill.withValues(
                                  alpha: 0.85,
                                ),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.12),
                                ),
                              ),
                              child: Text(
                                '${_source?.quality ?? 'Auto'} ▾',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          NobarGlassCircle(
                            icon: _full
                                ? LucideIcons.minimize_2
                                : LucideIcons.maximize_2,
                            size: 30,
                            iconSize: 14,
                            onTap: () => _setFull(!_full),
                          ),
                        ],
                      ),
                      const Spacer(),
                      if (ctl && _ready && !v.isBuffering)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            NobarSeekButton(
                              label: '-10s',
                              onTap: () => _control(
                                playing,
                                v.position - const Duration(seconds: 10),
                              ),
                            ),
                            const SizedBox(width: 22),
                            NobarGlassCircle(
                              icon: playing
                                  ? LucideIcons.pause
                                  : LucideIcons.play,
                              size: _full ? 58 : 52,
                              iconSize: _full ? 24 : 22,
                              onTap: () => _control(
                                !playing,
                                v.position,
                                type: playing ? 'pause' : 'play',
                              ),
                            ),
                            const SizedBox(width: 22),
                            NobarSeekButton(
                              label: '+10s',
                              onTap: () => _control(
                                playing,
                                v.position + const Duration(seconds: 10),
                              ),
                            ),
                          ],
                        )
                      else if (!ctl)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'Dikontrol host',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      const Spacer(),
                      Row(
                        children: [
                          Text(
                            _fmt(v.position),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            ' / ${_fmt(v.duration)}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.68),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const Spacer(),
                          if (!ctl)
                            const Text(
                              'Tidak bisa geser',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                      SliderTheme(
                        data: SliderThemeData(
                          trackHeight: 3,
                          activeTrackColor: LeviathanColors.primaryPurple,
                          inactiveTrackColor: Colors.white24,
                          thumbColor: Colors.white,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 12,
                          ),
                        ),
                        child: Slider(
                          max: max <= 0 ? 1.0 : max,
                          value: pos.clamp(0.0, max <= 0 ? 1.0 : max),
                          onChanged: ctl
                              ? (x) => setState(() => _drag = x)
                              : null,
                          onChangeEnd: ctl
                              ? (x) {
                                  setState(() => _drag = null);
                                  _control(
                                    playing,
                                    Duration(milliseconds: x.round()),
                                  );
                                }
                              : null,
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
    );
  }

  /// Video dengan lapisan partikel emoji di atasnya.
  Widget _stage() => Stack(
    fit: StackFit.expand,
    children: [
      _player(),
      for (final p in _particles)
        Positioned(
          right: 54,
          bottom: 42,
          child: NobarEmojiBurst(
            key: ValueKey<int>(p.id),
            particle: p,
            onDone: () => _removeParticle(p.id),
          ),
        ),
      if (_interrupted && !_isHost)
        Center(
          child: NobarPill(
            label: 'Ketuk untuk lanjut',
            active: true,
            height: 36,
            onTap: _resumeAfterInterrupt,
          ),
        ),
    ],
  );

  /// Baris info di bawah video: judul, kode, status koneksi, dan tombol.
  Widget _info(NobarRoom r) {
    final ms = _repo.latencyMs;
    final status = _conn == 'reconnecting'
        ? 'Menyambung ulang…'
        : !r.aliveAt(_now)
        ? 'Host tidak aktif'
        : (_synced ? 'Tersinkron' : 'Menyesuaikan');
    final sub = [
      r.code,
      status,
      if (ms != null) '$ms ms',
      if (_mixAudioForTest && !_isHost) 'selisih $_driftMs ms',
      '${r.viewers} menonton',
    ].join(' · ');
    final name = r.name.trim();
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.title,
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
                GestureDetector(
                  onTap: _copyCode,
                  child: Text(
                    name.isEmpty ? sub : '$name · $sub',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _conn == 'reconnecting'
                          ? LeviathanColors.warningAmber
                          : LeviathanColors.textMuted,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _isHost
              ? NobarPill(label: 'Undang', height: 32, onTap: _copyCode)
              : NobarPill(
                  label: 'Keluar',
                  height: 32,
                  danger: true,
                  onTap: _exit,
                ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _room;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_full) {
          _setFull(false);
        } else {
          _exit();
        }
      },
      child: Scaffold(
        backgroundColor: _full ? Colors.black : LeviathanColors.obsidian,
        body: r == null
            ? Center(
                child: _error == null
                    ? const CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: LeviathanColors.accentPurple,
                      )
                    : Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(_error!, textAlign: TextAlign.center),
                      ),
              )
            : _full
            ? _stage()
            : SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ColoredBox(color: Colors.black, child: _stage()),
                    ),
                    _info(r),
                    Expanded(
                      child: NobarRoomPanel(
                        room: r,
                        isHost: _isHost,
                        onEpisode: _playEpisode,
                        events: _eventCtl.stream,
                        onReaction: _burst,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
