import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/anime_detail_models.dart';
import '../../core/theme/leviathan_colors.dart';
import '../home/providers/home_providers.dart';
import 'nobar_repository.dart';

/// Panel di bawah video: tab Obrolan, Peserta, Episode, reaksi, dan input.
class NobarRoomPanel extends ConsumerStatefulWidget {
  const NobarRoomPanel({
    super.key,
    required this.room,
    required this.isHost,
    required this.onEpisode,
  });
  final NobarRoom room;
  final bool isHost;
  final ValueChanged<AnimeEpisode> onEpisode;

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
  int _tab = 0;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Pesan gagal dikirim: $e')));
    }
  }

  Widget _avatar(String name, bool host) => CircleAvatar(
    radius: 15,
    backgroundColor: host
        ? LeviathanColors.primaryPurple
        : LeviathanColors.surfacePill,
    child: Text(
      name.isEmpty ? '?' : name[0].toUpperCase(),
      style: const TextStyle(fontSize: 12, color: Colors.white),
    ),
  );

  Widget _hostBadge() => Container(
    margin: const EdgeInsets.only(left: 6),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: LeviathanColors.surfacePill,
      borderRadius: BorderRadius.circular(6),
    ),
    child: const Text(
      'HOST',
      style: TextStyle(
        fontSize: 9,
        fontWeight: FontWeight.w800,
        color: LeviathanColors.accentPurple,
      ),
    ),
  );

  Widget _message(Map<String, dynamic> m) {
    final host = m['uid'] == widget.room.hostId;
    final name = '${m['name']}';
    final at = (m['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: host ? LeviathanColors.surfaceCard : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _avatar(name, host),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (host) _hostBadge(),
                    const SizedBox(width: 6),
                    Text(
                      '${two(at.hour)}:${two(at.minute)}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white38,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text('${m['text']}', style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabs(int chats, int people) => Container(
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      border: Border.all(color: Colors.white12),
      borderRadius: BorderRadius.circular(30),
    ),
    child: Row(
      children: [
        for (final (i, label) in [
          'Obrolan ($chats)',
          'Peserta ($people)',
          'Episode',
        ].indexed)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _tab = i),
              child: Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: _tab == i ? LeviathanColors.primaryPurple : null,
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _tab == i ? Colors.white : Colors.white60,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _people(List<Map<String, dynamic>> people) => ListView(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    children: [
      for (final p in people)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: _avatar('${p['name']}', p['uid'] == widget.room.hostId),
          title: Row(
            children: [
              Flexible(
                child: Text('${p['name']}', overflow: TextOverflow.ellipsis),
              ),
              if (p['uid'] == widget.room.hostId) _hostBadge(),
            ],
          ),
        ),
    ],
  );

  Widget _episodes() => FutureBuilder<AnimeDetail>(
    future: _detail,
    builder: (_, s) {
      if (s.hasError) {
        return const Center(child: Text('Gagal memuat episode.'));
      }
      if (!s.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final eps = [...s.data!.episodes]
        ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
      return Column(
        children: [
          if (!widget.isHost)
            const Text(
              'Hanya host yang bisa ganti episode',
              style: TextStyle(fontSize: 12, color: Colors.white54),
            ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(16),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 72,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
              ),
              itemCount: eps.length,
              itemBuilder: (_, i) {
                final active = eps[i].episodeId == widget.room.episodeId;
                return Material(
                  color: active
                      ? LeviathanColors.primaryPurple
                      : LeviathanColors.surfacePill,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: widget.isHost && !active
                        ? () => widget.onEpisode(eps[i])
                        : null,
                    child: Center(child: Text('${eps[i].episodeNumber}')),
                  ),
                );
              },
            ),
          ),
        ],
      );
    },
  );

  Widget _composer() => SafeArea(
    top: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(height: 1, color: Colors.white12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final e in const ['🔥', '😂', '😮', '👏', '❤️'])
              IconButton(
                onPressed: () => _send(e, fromInput: false),
                icon: Text(e, style: const TextStyle(fontSize: 20)),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  maxLength: 500,
                  onSubmitted: _send,
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: 'Tulis pesan ke room...',
                    isDense: true,
                    filled: true,
                    fillColor: LeviathanColors.surfaceCard,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 13,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: const BorderSide(color: Colors.white12),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: const BorderSide(
                        color: LeviathanColors.primaryPurple,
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
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<List<Map<String, dynamic>>>(
        stream: _messages,
        builder: (_, chat) => StreamBuilder<List<Map<String, dynamic>>>(
          stream: _members,
          builder: (_, mem) {
            final messages = chat.data ?? const [];
            final now = DateTime.now();
            final people = (mem.data ?? const []).where((p) {
              final seen = (p['lastSeen'] as Timestamp?)?.toDate();
              return seen == null || now.difference(seen).inSeconds < 90;
            }).toList();
            return Column(
              children: [
                _tabs(messages.length, people.length),
                Expanded(
                  child: _tab == 1
                      ? _people(people)
                      : _tab == 2
                      ? _episodes()
                      : ListView.builder(
                          reverse: true,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: messages.length,
                          itemBuilder: (_, i) => _message(messages[i]),
                        ),
                ),
                if (_tab == 0) _composer(),
              ],
            );
          },
        ),
      );
}
