import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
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
import 'nobar_room_panel.dart';
import 'nobar_repository.dart';
import 'nobar_ui.dart';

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
  bool _controls = false, _synced = true;
  Timer? _hideTimer;
  StreamSubscription<NobarRoom?>? _sub;
  Timer? _syncTimer;
  NobarRoom? _room;
  VideoPlayerController? _video;
  List<StreamServerOption> _sources = const [];
  StreamServerOption? _source;
  Duration _clockOffset = Duration.zero;
  String _loadedEpisode = '';
  String? _error;
  double? _drag;
  int _ticks = 0, _loadToken = 0, _particleSeq = 0;
  bool _closed = false, _full = false;
  DateTime _lastAction = DateTime(0), _lastSeek = DateTime(0);
  Timer? _bufferTimer;
  bool _sentBuffering = false, _syncing = false;
  final List<NobarEmojiParticle> _particles = [];

  bool get _isHost => _room?.hostId == _repo.user.uid;
  bool get _canControl => _isHost || (_room?.allowControl ?? false);
  DateTime get _now => DateTime.now().add(_clockOffset);
  bool get _ready => _video?.value.isInitialized ?? false;

  /// Posisi yang seharusnya diputar saat ini menurut server.
  Duration get _target {
    final r = _room!;
    var s = r.position;
    if (r.playing && !r.buffering && r.updatedAt != null) {
      s += _now.difference(r.updatedAt!).inMilliseconds / 1000;
    }
    return Duration(milliseconds: (s.clamp(0, 86400) * 1000).round());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = _repo
        .watchRoom(widget.code)
        .listen(
          _onRoom,
          onError: (Object e) =>
              setState(() => _error = 'Koneksi room gagal: $e'),
        );
    unawaited(_ping());
    _syncTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  Future<void> _ping() async {
    try {
      final offset = await _repo.ping(widget.code);
      if (offset != null) _clockOffset = offset;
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
    final old = _room;
    final expected = old == null ? Duration.zero : _target;
    setState(() => _room = room);
    // Play/geser dari orang lain langsung diikuti.
    if (_ready &&
        old != null &&
        room.updatedBy != _repo.user.uid &&
        (room.playing != old.playing ||
            (_target - expected).inMilliseconds.abs() > 4000)) {
      if ((_video!.value.position - _target).inMilliseconds.abs() > 2000) {
        _lastAction = _lastSeek = DateTime.now();
        unawaited(_video!.seekTo(_target));
      }
    }
    if (room.episodeId != _loadedEpisode) {
      unawaited(_loadEpisode(room));
    } else {
      unawaited(_sync());
    }
  }

  void _onTick() {
    final r = _room;
    if (r == null || _closed) return;
    _ticks++;
    // Heartbeat tiap 15 detik (host) atau 30 detik (penonton).
    if (_isHost && _ticks % 15 == 0) {
      unawaited(_hostBeat());
    } else if (!_isHost && _ticks % 30 == 0) {
      unawaited(_ping());
    }
    // Host adalah acuan: kirim posisi aslinya tiap 5 detik. Ini juga
    // menghapus status buffering yang mungkin tertinggal.
    final v = _video?.value;
    if (_isHost &&
        r.playing &&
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
    unawaited(_sync());
    final synced =
        !_ready ||
        !r.playing ||
        (_video!.value.position - _target).inMilliseconds.abs() < 2500;
    if (synced != _synced && mounted) setState(() => _synced = synced);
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

  Map<String, dynamic> _anchor(bool playing, Duration pos) => {
    'playing': playing,
    'position': pos.inMilliseconds / 1000,
    'updatedAt': FieldValue.serverTimestamp(),
    'updatedBy': _repo.user.uid,
    'buffering': false,
  };

  /// Penonton mengejar host tanpa sering seek (seek memicu buffering ulang).
  Future<void> _sync() async {
    final r = _room, c = _video;
    if (_syncing || r == null || c == null || !c.value.isInitialized) return;
    _syncing = true;
    try {
      final target = _target;
      var play = r.playing && target < c.value.duration;
      var speed = 1.0;
      if (!_isHost) {
        play = play && !r.buffering && r.aliveAt(_now);
        final behind = (target - c.value.position).inMilliseconds;
        final canSeek =
            !c.value.isBuffering &&
            DateTime.now().difference(_lastSeek).inSeconds >= 10;
        if (behind.abs() > 8000 && canSeek) {
          _lastSeek = DateTime.now();
          // Dilebihkan sedikit untuk waktu memuat setelah lompat.
          await c.seekTo(target + Duration(seconds: play ? 2 : 0));
        } else if (play && behind < -1500 && behind >= -8000) {
          play = false; // terlalu maju: tunggu sampai tersusul
        } else if (play && behind > 1200) {
          speed = 1.15; // tertinggal sedikit: percepat halus
        }
      }
      if (c != _video) return;
      if (c.value.playbackSpeed != speed) await c.setPlaybackSpeed(speed);
      if (play && !c.value.isPlaying) await c.play();
      if (!play && c.value.isPlaying) await c.pause();
    } finally {
      _syncing = false;
    }
  }

  /// Host memberi tahu penonton saat videonya sedang buffering.
  void _watchHostBuffering() {
    final v = _video?.value;
    if (v == null || !_isHost || !(_room?.playing ?? false)) return;
    if (v.isBuffering == _sentBuffering) {
      _bufferTimer?.cancel();
      _bufferTimer = null;
      return;
    }
    _bufferTimer ??= Timer(const Duration(milliseconds: 800), () {
      _bufferTimer = null;
      final now = _video?.value;
      if (!mounted || _closed || now == null) return;
      // Sudah di-pause sejak timer dibuat: jangan diputar lagi.
      if (!(_room?.playing ?? false)) return;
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

  Future<void> _loadEpisode(NobarRoom room) async {
    _loadedEpisode = room.episodeId;
    final token = ++_loadToken;
    final previous = _video;
    setState(() {
      _video = null;
      _error = null;
      _sources = const [];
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
      final first = _sources.indexWhere((s) => s.quality == '480p');
      await _open(_sources[first < 0 ? 0 : first]);
    } catch (e) {
      if (mounted && token == _loadToken) {
        setState(() => _error = 'Gagal memuat video: $e');
      }
    }
  }

  Future<void> _open(StreamServerOption s) async {
    final token = ++_loadToken;
    final old = _video;
    setState(() {
      _video = null;
      _source = s;
      _error = null;
    });
    await old?.dispose();
    final uri = Uri.tryParse(s.url.trim());
    if (uri == null || uri.scheme != 'https' && uri.scheme != 'http') {
      setState(() => _error = 'Tautan stream tidak valid.');
      return;
    }
    final c = VideoPlayerController.networkUrl(
      uri,
      httpHeaders: s.headers,
      viewType: DeviceControlsService.isAndroid
          ? VideoViewType.platformView
          : VideoViewType.textureView,
    );
    try {
      await c.initialize().timeout(const Duration(seconds: 15));
    } catch (_) {
      await c.dispose();
      if (mounted && token == _loadToken) {
        setState(
          () => _error = 'Sumber ini gagal diputar. Coba kualitas lain.',
        );
      }
      return;
    }
    if (!mounted || token != _loadToken) return c.dispose();
    _sentBuffering = false;
    c.addListener(_watchHostBuffering);
    setState(() => _video = c);
    unawaited(DeviceControlsService.setKeepScreenOn(true));
    await c.seekTo(_target);
    // Room baru / episode baru: mulai setelah video host siap.
    if (_isHost && !_room!.playing && _room!.position == 0) {
      await _control(true, Duration.zero);
    }
    await _sync();
  }

  /// Aksi play/pause/geser dari pengguna yang berhak.
  Future<void> _control(bool playing, Duration pos) async {
    if (!_canControl || !_ready) return;
    _lastAction = DateTime.now();
    _sentBuffering = false;
    final max = _video!.value.duration;
    final p = pos < Duration.zero ? Duration.zero : (pos > max ? max : pos);
    try {
      _bufferTimer?.cancel();
      _bufferTimer = null;
      final video = _video!;
      // Status room ditulis lebih dulu; seek bisa memicu buffering.
      final write = _repo.update(widget.code, _anchor(playing, p));
      if (_isHost) {
        if (!playing) await video.pause();
        if ((video.value.position - p).inMilliseconds.abs() > 1000) {
          await video.seekTo(p);
        }
      }
      await write;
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

  /// Reaksi emoji: tampilkan partikel yang naik di atas video.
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
        unawaited(_control(false, _video!.value.position));
      }
      _syncTimer?.cancel();
      _video?.pause();
    } else if (state == AppLifecycleState.resumed) {
      _syncTimer?.cancel();
      _syncTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
      unawaited(_isHost ? _hostBeat() : _ping());
      unawaited(_sync());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _syncTimer?.cancel();
    _bufferTimer?.cancel();
    _video?.dispose();
    _hideTimer?.cancel();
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

  /// Video + HUD ala Omnime: pill judul & kualitas di atas, kontrol tengah
  /// (lompat ±10s), dan scrubber + jam di bawah.
  Widget _surface() {
    final c = _video;
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: LeviathanColors.textSecondary,
              fontSize: 13,
            ),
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
    final playing = _room?.playing ?? false;
    final ctl = _canControl;
    final pad = _full ? 18.0 : 10.0;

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
                              icon: playing ? LucideIcons.pause : LucideIcons.play,
                              size: _full ? 58 : 52,
                              iconSize: _full ? 24 : 22,
                              onTap: () => _control(!playing, v.position),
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
    ],
  );

  /// Baris info di bawah video: judul, kode & status, tombol Undang / Keluar.
  Widget _info(NobarRoom r) {
    final ms = _repo.latencyMs;
    final status = !r.aliveAt(_now)
        ? 'Host tidak aktif'
        : (_synced ? 'Tersinkron' : 'Menyesuaikan');
    final sub = [
      r.code,
      status,
      if (ms != null) '$ms ms',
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
                    style: const TextStyle(
                      color: LeviathanColors.textMuted,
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
