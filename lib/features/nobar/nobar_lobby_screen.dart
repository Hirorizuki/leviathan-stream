import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../core/theme/leviathan_colors.dart';
import '../../core/widgets/leviathan_artwork.dart';
import '../../core/widgets/leviathan_toast.dart';
import '../../core/widgets/liquid_glass.dart';
import 'nobar_picker.dart';
import 'nobar_repository.dart';
import 'nobar_room_screen.dart';
import 'nobar_ui.dart';

/// Daftar room publik + gabung dengan kode + buat room. Gaya Omnime.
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

  void _toast(String m) => showLeviathanToast(
    context,
    message: m,
    icon: LucideIcons.key_round,
    tone: LeviathanToastTone.warning,
  );

  void _open(String code) => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => NobarRoomScreen(code: code)));

  Future<void> _join() async {
    HapticFeedback.lightImpact();
    final code = _code.text.trim().toUpperCase();
    if (code.length != 6) return _toast('Kode room terdiri dari 6 karakter.');
    try {
      final room = await NobarRepository.instance.find(code);
      if (!mounted) return;
      if (room == null || !room.aliveAt(DateTime.now())) {
        return _toast('Room $code tidak ditemukan atau sudah ditutup.');
      }
      _code.clear();
      _open(code);
    } catch (e) {
      if (mounted) _toast('Gagal bergabung: $e');
    }
  }

  Future<void> _create() async {
    HapticFeedback.lightImpact();
    final code = await nobarSheet<String>(context, const _CreateSheet());
    if (code != null && mounted) _open(code);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LeviathanColors.obsidian,
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<List<NobarRoom>>(
          stream: _rooms,
          builder: (context, snap) {
            final now = DateTime.now();
            final rooms = (snap.data ?? const <NobarRoom>[])
                .where((r) => r.aliveAt(now))
                .toList();
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
              children: [
                Row(
                  children: [
                    NobarGlassCircle(
                      icon: LucideIcons.chevron_left,
                      size: 38,
                      iconSize: 19,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 12),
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
                    NobarPill(
                      label: '+ Buat Room',
                      active: true,
                      height: 36,
                      fontSize: 12.5,
                      onTap: _create,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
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
                          tintAlpha: 0.24,
                          borderWidth: 1.1,
                          showShadow: false,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Row(
                            children: [
                              const Icon(
                                LucideIcons.key_round,
                                size: 16,
                                color: LeviathanColors.textSecondary,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: TextField(
                                  controller: _code,
                                  maxLength: 6,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  textInputAction: TextInputAction.go,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.allow(
                                      RegExp('[a-zA-Z0-9]'),
                                    ),
                                  ],
                                  onSubmitted: (_) => _join(),
                                  cursorColor: LeviathanColors.accentPurple,
                                  style: const TextStyle(
                                    color: LeviathanColors.textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  decoration: const InputDecoration(
                                    counterText: '',
                                    hintText: 'Masukkan kode room (6 karakter)',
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
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    NobarPill(
                      label: 'Gabung',
                      height: 44,
                      fontSize: 13,
                      onTap: _join,
                    ),
                  ],
                ),
                const SizedBox(height: 24),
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
                  snap.hasError
                      ? 'Gagal memuat daftar'
                      : '${rooms.length} room publik · diperbarui otomatis',
                  style: const TextStyle(
                    color: LeviathanColors.textMuted,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 14),
                if (snap.hasError)
                  NobarStateCard(
                    icon: LucideIcons.wifi_off,
                    title: 'Gagal memuat room Nobar',
                    subtitle: '${snap.error}',
                  )
                else if (!snap.hasData)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: LeviathanColors.primaryPurple,
                      ),
                    ),
                  )
                else if (rooms.isEmpty)
                  NobarStateCard(
                    icon: LucideIcons.tv,
                    title: 'Belum ada room publik aktif',
                    subtitle:
                        'Buat room baru untuk nonton bareng, atau masukkan kode room privat dari temanmu.',
                    actionLabel: '+ Buat Room',
                    onAction: _create,
                  )
                else
                  for (var i = 0; i < rooms.length; i++) ...[
                    _RoomCard(
                      room: rooms[i],
                      highlight: i == 0,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        _open(rooms[i].code);
                      },
                    ),
                    if (i < rooms.length - 1) const SizedBox(height: 12),
                  ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Kartu room: poster kiri dengan badge LIVE, judul, host, dan tombol gabung.
class _RoomCard extends StatelessWidget {
  const _RoomCard({
    required this.room,
    required this.highlight,
    required this.onTap,
  });

  final NobarRoom room;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final named = room.name.trim();
    final pos = nobarFmt(Duration(milliseconds: (room.position * 1000).round()));
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 124,
        decoration: BoxDecoration(
          color: LeviathanColors.surfaceCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 118,
              child: LeviathanArtwork(imageUrl: room.posterUrl, fit: BoxFit.cover),
            ),
            Positioned(
              left: 52,
              top: 0,
              bottom: 0,
              width: 68,
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0x00191221),
                      LeviathanColors.surfaceCard,
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 10,
              top: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xB80C0711),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                ),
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
                      'LIVE · ${room.viewers}',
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
                      named.isEmpty ? 'Room ${room.code}' : '$named · ${room.code}',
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
                      '${room.title} · EP ${room.episode}',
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
                      'Host ${room.hostName} · $pos',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: LeviathanColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    const Spacer(),
                    NobarPill(
                      label: 'Gabung Room ›',
                      active: highlight,
                      height: 28,
                      fontSize: 11.5,
                      onTap: onTap,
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

/// Sheet `Buat Room Nobar`: pilih anime, nama, privasi, dan kontrol bersama.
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

  Widget _segment(String label, bool active, VoidCallback onTap) =>
      Expanded(
        child: GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: active
                  ? LeviathanColors.primaryPurple
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : LeviathanColors.textMuted,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = _pick;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const LeviathanGlassSheetGrabber(),
          const SizedBox(height: 12),
          LeviathanGlassSheetHeader(
            title: 'Buat Room Nobar',
            subtitle: 'Undang teman nonton bareng secara sinkron',
            onClose: () => Navigator.of(context).pop(),
          ),
          const SizedBox(height: 14),
          GestureDetector(
            onTap: () async {
              final picked = await nobarSheet<NobarPick>(
                context,
                const NobarAnimePicker(),
              );
              if (picked != null && mounted) setState(() => _pick = picked);
            },
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
              decoration: BoxDecoration(
                color: LeviathanColors.surfaceCard.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 42,
                      height: 54,
                      child: p == null
                          ? Container(
                              color: LeviathanColors.surfacePill,
                              child: const Icon(
                                LucideIcons.tv,
                                size: 18,
                                color: LeviathanColors.textMuted,
                              ),
                            )
                          : LeviathanArtwork(
                              imageUrl: p.poster,
                              fit: BoxFit.cover,
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p?.title ?? 'Pilih anime',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: LeviathanColors.textPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          p == null
                              ? 'Belum dipilih'
                              : 'Episode ${p.episode.episodeNumber} · Sub Indo',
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
                  const SizedBox(width: 8),
                  Container(
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: LeviathanColors.surfacePill,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                    child: const Text(
                      'Ganti ›',
                      style: TextStyle(
                        color: LeviathanColors.accentPurple,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            maxLength: 40,
            style: const TextStyle(
              color: LeviathanColors.textPrimary,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
            decoration: InputDecoration(
              counterText: '',
              labelText: 'Nama Room',
              labelStyle: const TextStyle(
                color: LeviathanColors.textMuted,
                fontSize: 12.5,
              ),
              hintText: 'Contoh: Nobar Santai Malam Minggu',
              hintStyle: const TextStyle(
                color: LeviathanColors.textMuted,
                fontSize: 13,
                fontWeight: FontWeight.w400,
              ),
              filled: true,
              fillColor: LeviathanColors.surfaceCard.withValues(alpha: 0.78),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: LeviathanColors.accentPurple),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            height: 44,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: LeviathanColors.surfaceCard.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              children: [
                _segment('Room Publik', _public, () => setState(() => _public = true)),
                _segment('Privat (Kode)', !_public, () => setState(() => _public = false)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            decoration: BoxDecoration(
              color: LeviathanColors.surfaceCard.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Semua anggota boleh kontrol',
                style: TextStyle(
                  color: LeviathanColors.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: const Text(
                'Jika mati, hanya host yang bisa play, pause, dan geser.',
                style: TextStyle(
                  color: LeviathanColors.textMuted,
                  fontSize: 11.5,
                ),
              ),
              value: _allowControl,
              onChanged: (v) => setState(() => _allowControl = v),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: LeviathanColors.surfaceCard.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(
                    LucideIcons.shield_check,
                    size: 16,
                    color: LeviathanColors.accentPurple,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _public
                        ? 'Kode unik 6 karakter dibuat otomatis. Room publik tampil di daftar dan bisa dimasuki siapa saja.'
                        : 'Kode unik 6 karakter dibuat otomatis. Room privat tidak tampil di daftar dan hanya bisa dimasuki lewat kode.',
                    style: const TextStyle(
                      color: LeviathanColors.textSecondary,
                      fontSize: 11.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(color: LeviathanColors.dangerText),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(
              onPressed: p == null || _busy ? null : _submit,
              style: FilledButton.styleFrom(
                backgroundColor: LeviathanColors.primaryPurple,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
              ),
              child: Text(
                _busy ? 'Membuat...' : 'Mulai Nobar Sekarang',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
