import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/leviathan_colors.dart';
import 'nobar_picker.dart';
import 'nobar_repository.dart';
import 'nobar_room_screen.dart';

class NobarLobbyScreen extends StatefulWidget {
  const NobarLobbyScreen({super.key});
  @override
  State<NobarLobbyScreen> createState() => _NobarLobbyScreenState();
}

class _NobarLobbyScreenState extends State<NobarLobbyScreen> {
  final _code = TextEditingController();
  final _rooms = NobarRepository.instance.watchPublic();
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    // Supaya room yang host-nya sudah pergi hilang dari daftar.
    _tick = Timer.periodic(const Duration(seconds: 20), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    _code.dispose();
    super.dispose();
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  void _open(String code) =>
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => NobarRoomScreen(code: code)));

  Future<void> _join() async {
    final code = _code.text.trim().toUpperCase();
    if (code.length != 6) return _toast('Kode room terdiri dari 6 karakter.');
    try {
      final room = await NobarRepository.instance.find(code);
      if (!mounted) return;
      if (room == null || !room.aliveAt(DateTime.now())) {
        return _toast('Room $code tidak ditemukan atau sudah ditutup.');
      }
      _open(code);
    } catch (e) {
      if (mounted) _toast('Gagal bergabung: $e');
    }
  }

  Future<void> _create() async {
    final code = await nobarSheet<String>(context, const _CreateSheet());
    if (code != null && mounted) _open(code);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Nonton Bareng')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: LeviathanColors.primaryPurple,
        foregroundColor: Colors.white,
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: const Text('Buat room'),
      ),
      body: StreamBuilder<List<NobarRoom>>(
        stream: _rooms,
        builder: (context, snap) {
          final now = DateTime.now();
          final rooms = (snap.data ?? []).where((r) => r.aliveAt(now)).toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _code,
                      maxLength: 6,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                          RegExp('[a-zA-Z0-9]'),
                        ),
                      ],
                      onSubmitted: (_) => _join(),
                      decoration: const InputDecoration(
                        counterText: '',
                        hintText: 'Kode room',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(onPressed: _join, child: const Text('Gabung')),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                'Room publik (${rooms.length})',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              if (snap.hasError)
                Text('Gagal memuat room: ${snap.error}')
              else if (!snap.hasData)
                const Center(child: CircularProgressIndicator())
              else if (rooms.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Text(
                    'Belum ada room publik. Buat room dan ajak temanmu.',
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final r in rooms)
                Card(
                  color: LeviathanColors.surfaceCard,
                  child: ListTile(
                    onTap: () => _open(r.code),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        r.posterUrl,
                        width: 40,
                        height: 56,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(Icons.movie),
                      ),
                    ),
                    title: Text(
                      r.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${r.title} · EP ${r.episode}\nHost ${r.hostName}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.person, size: 16),
                        Text(' ${r.viewers}'),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _CreateSheet extends StatefulWidget {
  const _CreateSheet();
  @override
  State<_CreateSheet> createState() => _CreateSheetState();
}

class _CreateSheetState extends State<_CreateSheet> {
  final _name = TextEditingController();
  NobarPick? _pick;
  bool _public = true, _allowControl = false, _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final p = _pick!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final code = await NobarRepository.instance.create(
        name: _name.text,
        isPublic: _public,
        allowControl: _allowControl,
        animeId: p.animeId,
        title: p.title,
        posterUrl: p.poster,
        episode: p.episode.episodeNumber,
        episodeId: p.episode.episodeId,
      );
      if (mounted) Navigator.pop(context, code);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Gagal membuat room: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Buat room nobar',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.live_tv_rounded),
          title: Text(_pick?.title ?? 'Pilih anime'),
          subtitle: _pick == null
              ? null
              : Text('Episode ${_pick!.episode.episodeNumber}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final p = await nobarSheet<NobarPick>(
              context,
              const NobarAnimePicker(),
            );
            if (p != null && mounted) setState(() => _pick = p);
          },
        ),
        TextField(
          controller: _name,
          maxLength: 40,
          decoration: const InputDecoration(labelText: 'Nama room (opsional)'),
        ),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('Publik')),
            ButtonSegment(value: false, label: Text('Privat (kode)')),
          ],
          selected: {_public},
          onSelectionChanged: (s) => setState(() => _public = s.first),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Semua anggota boleh kontrol'),
          subtitle: const Text(
            'Jika mati, hanya host yang bisa play, pause, dan geser.',
          ),
          value: _allowControl,
          onChanged: (v) => setState(() => _allowControl = v),
        ),
        if (_error != null)
          Text(
            _error!,
            style: const TextStyle(color: LeviathanColors.dangerText),
          ),
        FilledButton(
          onPressed: _pick == null || _busy ? null : _submit,
          child: Text(_busy ? 'Membuat...' : 'Mulai nobar'),
        ),
      ],
    ),
  );
}
