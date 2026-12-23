import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show FieldValue;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../core/services/device_controls_service.dart';
import '../../core/theme/leviathan_colors.dart';
import '../home/providers/home_providers.dart';
import '../player/models/stream_models.dart';
import 'nobar_picker.dart';
import 'nobar_repository.dart';

class NobarRoomScreen extends ConsumerStatefulWidget {
  const NobarRoomScreen({super.key, required this.code});
  final String code;
  @override
  ConsumerState<NobarRoomScreen> createState() => _NobarRoomScreenState();
}

class _NobarRoomScreenState extends ConsumerState<NobarRoomScreen>
    with WidgetsBindingObserver {
  final _repo = NobarRepository.instance;
  final _chat = TextEditingController();
  late final Stream<List<Map<String, dynamic>>> _messages = _repo.watchChat(
    widget.code,
  );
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
  int _ticks = 0, _loadToken = 0;
  bool _closed = false, _full = false;
  DateTime _lastAction = DateTime(0), _lastSeek = DateTime(0);
  Timer? _bufferTimer;
  bool _sentBuffering = false, _syncing = false;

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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Host sudah menutup room.')));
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
          () => _error = 'Episode ini tidak punya stream MP4/HLS, jadi tidak bisa disinkronkan. Pilih episode lain.',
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
      if (_isHost) await _video!.seekTo(p);
      await _repo.update(widget.code, _anchor(playing, p));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gagal: $e')));
      }
    }
  }

  Future<void> _changeEpisode() async {
    final r = _room!;
    final ep = await pickEpisode(context, ref, r.animeId, r.title, r.episode);
    if (ep == null || !mounted) return;
    await _repo.update(widget.code, {
      'episode': ep.episodeNumber,
      'episodeId': ep.episodeId,
      ..._anchor(false, Duration.zero),
    });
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

  Future<void> _exit() async {
    if (_isHost) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Tutup room?'),
          content: const Text('Semua penonton akan dikeluarkan.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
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
    _chat.dispose();
    unawaited(DeviceControlsService.setKeepScreenOn(false));
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  String _fmt(Duration d) {
    final s = d.inSeconds % 60;
    return '${d.inMinutes}:${s.toString().padLeft(2, '0')}';
  }

  Widget _player() {
    final c = _video;
    if (c == null || _error != null) return _surface();
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: c,
      builder: (_, __, ___) => _surface(),
    );
  }

  Widget _surface() {
    final c = _video;
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(_error!, textAlign: TextAlign.center),
        ),
      );
    }
    if (c == null) return const Center(child: CircularProgressIndicator());
    final v = c.value;
    final max = v.duration.inMilliseconds.toDouble();
    final pos = _drag ?? v.position.inMilliseconds.toDouble();
    return Stack(
      children: [
        Center(
          child: AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(c)),
        ),
        if (v.isBuffering) const Center(child: CircularProgressIndicator()),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ColoredBox(
            color: LeviathanColors.glassDarkTint,
            child: Row(
              children: [
                IconButton(
                  onPressed: _canControl
                      ? () => _control(!_room!.playing, v.position)
                      : null,
                  icon: Icon(_room!.playing ? Icons.pause : Icons.play_arrow),
                ),
                Text(_fmt(v.position), style: const TextStyle(fontSize: 12)),
                Expanded(
                  child: Slider(
                    max: max <= 0 ? 1.0 : max,
                    value: pos.clamp(0.0, max <= 0 ? 1.0 : max),
                    onChanged: _canControl
                        ? (x) => setState(() => _drag = x)
                        : null,
                    onChangeEnd: (x) {
                      setState(() => _drag = null);
                      _control(
                        _room!.playing,
                        Duration(milliseconds: x.round()),
                      );
                    },
                  ),
                ),
                Text(_fmt(v.duration), style: const TextStyle(fontSize: 12)),
                PopupMenuButton<StreamServerOption>(
                  icon: const Icon(Icons.high_quality_outlined),
                  onSelected: _open,
                  itemBuilder: (_) => [
                    for (final s in _sources)
                      CheckedPopupMenuItem(
                        value: s,
                        checked: s.id == _source?.id,
                        child: Text('${s.quality} · ${s.shortLabel}'),
                      ),
                  ],
                ),
                IconButton(
                  onPressed: () => _setFull(!_full),
                  icon: Icon(_full ? Icons.fullscreen_exit : Icons.fullscreen),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _send() async {
    final text = _chat.text.trim();
    if (text.isEmpty) return;
    _chat.clear();
    try {
      await _repo.send(widget.code, text);
    } catch (e) {
      _chat.text = text;
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Pesan gagal dikirim: $e')));
      }
    }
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
        backgroundColor: LeviathanColors.obsidian,
        appBar: _full
            ? null
            : AppBar(
                title: Text(r?.name ?? 'Nobar'),
                actions: [
                  TextButton.icon(
                    icon: const Icon(Icons.copy, size: 16),
                    label: Text(widget.code),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: widget.code));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Kode room disalin')),
                      );
                    },
                  ),
                ],
              ),
        body: r == null
            ? Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : Text(_error!),
              )
            : _full
            ? _player()
            : Column(
                children: [
                  AspectRatio(aspectRatio: 16 / 9, child: _player()),
                  ListTile(
                    title: Text(
                      '${r.title} · EP ${r.episode}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      !r.aliveAt(_now)
                          ? 'Host sedang tidak aktif'
                          : '${r.viewers} menonton · Host ${r.hostName}',
                    ),
                    trailing: _isHost
                        ? TextButton(
                            onPressed: _changeEpisode,
                            child: const Text('Ganti episode'),
                          )
                        : null,
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: StreamBuilder<List<Map<String, dynamic>>>(
                      stream: _messages,
                      builder: (_, s) => ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.all(12),
                        itemCount: s.data?.length ?? 0,
                        itemBuilder: (_, i) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '${s.data![i]['name']}  ',
                                  style: const TextStyle(
                                    color: LeviathanColors.accentPurple,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                TextSpan(text: '${s.data![i]['text']}'),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _chat,
                              maxLength: 500,
                              onSubmitted: (_) => _send(),
                              decoration: const InputDecoration(
                                counterText: '',
                                hintText: 'Tulis pesan',
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: _send,
                            icon: const Icon(Icons.send),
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
