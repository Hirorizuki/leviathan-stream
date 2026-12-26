import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/anime_detail_models.dart';
import '../../core/theme/leviathan_colors.dart';
import '../../core/widgets/leviathan_toast.dart';
import '../home/providers/home_providers.dart';
import 'nobar_repository.dart';
import 'nobar_ui.dart';

/// Panel di bawah video: tab Obrolan, Peserta, Episode, reaksi, dan input.
class NobarRoomPanel extends ConsumerStatefulWidget {
  const NobarRoomPanel({
    super.key,
    required this.room,
    required this.isHost,
    required this.onEpisode,
    required this.events,
    required this.onReaction,
  });

  final NobarRoom room;
  final bool isHost;
  final ValueChanged<AnimeEpisode> onEpisode;

  /// Event real-time dari room (reaksi, mengetik, play/pause, host).
  final Stream<NobarEvent> events;

  /// Dipanggil untuk setiap reaksi emoji yang masuk.
  final ValueChanged<String> onReaction;

  @override
  ConsumerState<NobarRoomPanel> createState() => _NobarRoomPanelState();
}

class _NobarRoomPanelState extends ConsumerState<NobarRoomPanel> {
  final _repo = NobarRepository.instance;
  final _input = TextEditingController();
  late final _messages = _repo.watchChat(widget.room.code);
  late final _members = _repo.watchMembers(widget.room.code);
  late final Future<AnimeDetail> _detail = ref
      .read(leviathanRepositoryProvider)
      .fetchAnimeDetail(widget.room.animeId);
  final _typing = <String, ({String name, DateTime at})>{};
  StreamSubscription<NobarEvent>? _evSub;
  Timer? _typingTimer;
  DateTime _lastTypingSent = DateTime(0);
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _evSub = widget.events.listen(_onEvent);
    // Buang indikator "mengetik" yang sudah lewat 3 detik.
    _typingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _typing.isEmpty) return;
      final now = DateTime.now();
      final before = _typing.length;
      _typing.removeWhere((_, v) => now.difference(v.at).inSeconds >= 3);
      if (_typing.length != before) setState(() {});
    });
  }

  @override
  void dispose() {
    _evSub?.cancel();
    _typingTimer?.cancel();
    _input.dispose();
    super.dispose();
  }

  void _onEvent(NobarEvent e) {
    if (!mounted) return;
    if (e.type == 'reaction') {
      if (kNobarReactions.contains(e.value)) widget.onReaction(e.value);
    } else if (e.type == 'typing' && e.uid != _repo.user.uid) {
      setState(() => _typing[e.uid] = (name: e.name, at: DateTime.now()));
    }
  }

  void _onTyping(String v) {
    if (v.trim().isEmpty) return;
    final now = DateTime.now();
    if (now.difference(_lastTypingSent).inMilliseconds < 2000) return;
    _lastTypingSent = now;
    unawaited(_repo.sendEvent(widget.room.code, 'typing').catchError((_) {}));
  }

  Future<void> _send(String raw, {bool fromInput = true}) async {
    final text = raw.trim();
    if (text.isEmpty) return;
    if (fromInput) _input.clear();
    try {
      await _repo.send(widget.room.code, text);
    } catch (e) {
      if (!mounted) return;
      if (fromInput) _input.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Pesan gagal dikirim: $e')),
      );
    }
  }

  Future<void> _react(String emoji) async {
    try {
      await _repo.sendEvent(widget.room.code, 'reaction', value: emoji);
    } catch (_) {}
  }

  /// Host menekan lama peserta untuk menyerahkan peran host.
  Future<void> _confirmTransfer(String uid, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: LeviathanColors.surfaceCard,
        title: Text('Jadikan $name host?'),
        content: const Text(
          'Kamu akan jadi penonton biasa. Host baru bisa mengatur play, pause, dan episode.',
        ),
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
            child: const Text('Serahkan'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.transferHost(widget.room.code, uid, name);
    } catch (e) {
      if (mounted) {
        showLeviathanToast(
          context,
          message: 'Gagal memindahkan host: $e',
          icon: Icons.error_outline,
          tone: LeviathanToastTone.error,
        );
      }
    }
  }

  Widget _tabs(int chats, int people) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
    child: NobarSlidingTabs(
      activeIndex: _tab,
      labels: ['Obrolan ($chats)', 'Peserta ($people)', 'Episode'],
      onChanged: (i) {
        HapticFeedback.selectionClick();
        setState(() => _tab = i);
      },
    ),
  );

  Widget _message(Map<String, dynamic> m) {
    final uid = '${m['uid']}';
    final host = uid == widget.room.hostId;
    final name = '${m['name']}';
    final at = (m['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: NobarChatRow(
        name: name,
        text: '${m['text']}',
        time: '${two(at.hour)}:${two(at.minute)}',
        host: host,
        color: nobarAvatarColor(uid, host: host),
      ),
    );
  }

  Widget _people(List<Map<String, dynamic>> people) => Container(
    margin: const EdgeInsets.symmetric(horizontal: 20),
    decoration: BoxDecoration(
      color: LeviathanColors.surfaceCard,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < people.length; i++) ...[
          _personRow(people[i]),
          if (i < people.length - 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(62, 0, 16, 0),
              child: Container(
                height: 1,
                color: Colors.white.withValues(alpha: 0.06),
              ),
            ),
        ],
        if (people.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'Belum ada peserta aktif.',
              style: TextStyle(color: LeviathanColors.textMuted, fontSize: 13),
            ),
          ),
      ],
    ),
  );

  Widget _personRow(Map<String, dynamic> p) {
    final uid = '${p['uid']}';
    final name = '${p['name']}';
    final host = uid == widget.room.hostId;
    final buffering = '${p['status']}' == 'buffering';
    final lat = p['latencyMs'];
    final latText = lat is num ? ' · ${lat.round()} ms' : '';
    final canTransfer = widget.isHost && !host;
    return GestureDetector(
      onLongPress: canTransfer ? () => _confirmTransfer(uid, name) : null,
      child: NobarParticipantRow(
        name: name,
        subtitle: host ? 'Host room' : 'Penonton$latText',
        host: host,
        color: nobarAvatarColor(uid, host: host),
        statusText: host
            ? 'Aktif'
            : buffering
            ? 'Buffering'
            : 'Sinkron',
        statusColor: !host && buffering
            ? LeviathanColors.warningAmber
            : LeviathanColors.successEmerald,
      ),
    );
  }

  Widget _episodes() => FutureBuilder<AnimeDetail>(
    future: _detail,
    builder: (_, s) {
      if (s.hasError) {
        return const Center(child: Text('Gagal memuat episode.'));
      }
      if (!s.hasData) {
        return const Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: LeviathanColors.accentPurple,
          ),
        );
      }
      final eps = [...s.data!.episodes]
        ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              widget.isHost
                  ? 'Ketuk episode untuk memutar bareng'
                  : 'Hanya host yang bisa ganti episode',
              style: const TextStyle(
                fontSize: 12,
                color: LeviathanColors.textMuted,
              ),
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 72,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
              ),
              itemCount: eps.length,
              itemBuilder: (_, i) {
                final active = eps[i].episodeId == widget.room.episodeId;
                final enabled = widget.isHost && !active;
                return GestureDetector(
                  onTap: enabled ? () => widget.onEpisode(eps[i]) : null,
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active
                          ? LeviathanColors.primaryPurple
                          : LeviathanColors.surfacePill,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Text(
                      '${eps[i].episodeNumber}',
                      style: TextStyle(
                        color: active
                            ? Colors.white
                            : LeviathanColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      );
    },
  );

  Widget _composer() => Container(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    decoration: BoxDecoration(
      color: const Color(0xFF0E0A16),
      border: Border(
        top: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
      ),
    ),
    child: SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final e in kNobarReactions)
                GestureDetector(
                  onTap: () => _react(e),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text(e, style: const TextStyle(fontSize: 20)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  maxLength: 500,
                  onChanged: _onTyping,
                  onSubmitted: _send,
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: 'Tulis pesan ke room...',
                    hintStyle: const TextStyle(
                      color: LeviathanColors.textMuted,
                      fontSize: 13,
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: LeviathanColors.surfaceCard,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 13,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: BorderSide(
                        color: Colors.white.withValues(alpha: 0.09),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: const BorderSide(
                        color: LeviathanColors.accentPurple,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: LeviathanColors.primaryPurple,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => _send(_input.text),
                icon: const Icon(Icons.send_rounded, size: 20),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<List<Map<String, dynamic>>>(
        stream: _messages,
        builder: (_, chat) => StreamBuilder<List<Map<String, dynamic>>>(
          stream: _members,
          builder: (_, mem) {
            final messages = chat.data ?? const <Map<String, dynamic>>[];
            final now = DateTime.now();
            final people = (mem.data ?? const <Map<String, dynamic>>[])
                .where((p) {
                  final seen = (p['lastSeen'] as Timestamp?)?.toDate();
                  return seen == null || now.difference(seen).inSeconds < 90;
                })
                .toList();
            final typingNames = _typing.values.map((v) => v.name).toList();
            final extra = typingNames.isEmpty ? 0 : 1;
            return Column(
              children: [
                _tabs(messages.length, people.length),
                Expanded(
                  child: _tab == 1
                      ? SingleChildScrollView(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: _people(people),
                        )
                      : _tab == 2
                      ? _episodes()
                      : messages.isEmpty && extra == 0
                      ? const Center(
                          child: Text(
                            'Belum ada pesan. Sapa teman nontonmu!',
                            style: TextStyle(
                              color: LeviathanColors.textMuted,
                              fontSize: 13,
                            ),
                          ),
                        )
                      : ListView.builder(
                          reverse: true,
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                          itemCount: messages.length + extra,
                          itemBuilder: (_, i) {
                            // Indeks 0 = paling bawah (paling baru).
                            if (extra == 1 && i == 0) {
                              return NobarTypingRow(names: typingNames);
                            }
                            return _message(messages[i - extra]);
                          },
                        ),
                ),
                if (_tab == 0) _composer(),
              ],
            );
          },
        ),
      );
}
