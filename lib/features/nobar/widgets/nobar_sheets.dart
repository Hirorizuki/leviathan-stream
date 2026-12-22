import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/anime_models.dart';
import '../../../core/theme/leviathan_colors.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/leviathan_artwork.dart';
import '../../home/providers/home_providers.dart';
import '../../profile/providers/profile_providers.dart';
import '../models/nobar_models.dart';

/// Liquid Glass bottom sheet (`Overlay / Buat Room Nobar`) to configure room
/// privacy, room name, anime/episode, and launch Nobar.
Future<NobarCreateSelection?> showCreateNobarSheet(
  BuildContext context, {
  AnimeItem? initialAnime,
  int initialEpisodeNumber = 1,
}) {
  return showLeviathanGlassSheet<NobarCreateSelection>(
    context: context,
    maxWidth: 440,
    builder: (sheetContext) {
      return _CreateNobarSheetBody(
        initialAnime: initialAnime,
        initialEpisodeNumber:
            initialEpisodeNumber > 0 ? initialEpisodeNumber : 1,
      );
    },
  );
}

class _CreateNobarSheetBody extends ConsumerStatefulWidget {
  const _CreateNobarSheetBody({
    required this.initialAnime,
    required this.initialEpisodeNumber,
  });

  final AnimeItem? initialAnime;
  final int initialEpisodeNumber;

  @override
  ConsumerState<_CreateNobarSheetBody> createState() =>
      _CreateNobarSheetBodyState();
}

class _CreateNobarSheetBodyState extends ConsumerState<_CreateNobarSheetBody> {
  final TextEditingController _roomNameCtrl = TextEditingController();
  AnimeItem? _selectedAnime;
  late int _selectedEpisode;
  NobarRoomPrivacy _privacy = NobarRoomPrivacy.publicRoom;

  @override
  void initState() {
    super.initState();
    _selectedAnime = widget.initialAnime;
    _selectedEpisode = widget.initialEpisodeNumber;
  }

  @override
  void dispose() {
    _roomNameCtrl.dispose();
    super.dispose();
  }

  AnimeItem _resolvedAnime() {
    if (_selectedAnime != null) return _selectedAnime!;
    final homeFeed = ref.read(homeFeedProvider).valueOrNull;
    final trending = homeFeed?.trendingWeekly ?? const <AnimeItem>[];
    if (trending.isNotEmpty) return trending.first;
    final latest = homeFeed?.latestEpisodes ?? const <AnimeItem>[];
    if (latest.isNotEmpty) return latest.first;
    return const AnimeItem(
      id: 'steel-ball-run',
      title: 'JoJo: Steel Ball Run',
      currentEpisode: 12,
    );
  }

  Future<void> _openAnimePicker() async {
    HapticFeedback.selectionClick();
    final picked = await showPickNobarAnimeSheet(
      context,
      initialAnime: _resolvedAnime(),
      initialEpisode: _selectedEpisode,
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedAnime = picked.anime;
        _selectedEpisode = picked.episodeNumber;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final anime = _resolvedAnime();

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        18,
        10,
        18,
        18 + MediaQuery.of(context).viewInsets.bottom,
      ),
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
          Container(
            padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
            decoration: BoxDecoration(
              color: LeviathanColors.surfaceCard.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.09),
              ),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 42,
                    height: 54,
                    child: LeviathanArtwork(
                      imageUrl: anime.posterUrl,
                      assetPath: anime.assetPoster,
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
                        anime.title,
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
                        'Episode $_selectedEpisode · Sub Indo',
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
                GestureDetector(
                  onTap: _openAnimePicker,
                  child: Container(
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1C2233),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                    child: const Center(
                      child: Text(
                        'Ganti ›',
                        style: TextStyle(
                          color: LeviathanColors.accentPurple,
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
          const SizedBox(height: 12),
          TextField(
            controller: _roomNameCtrl,
            maxLength: 48,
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
                borderSide: BorderSide(
                  color: Colors.white.withValues(alpha: 0.09),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: Colors.white.withValues(alpha: 0.09),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(
                  color: LeviathanColors.accentPurple,
                ),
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
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _PrivacySegment(
                    label: 'Room Publik',
                    active: _privacy == NobarRoomPrivacy.publicRoom,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _privacy = NobarRoomPrivacy.publicRoom);
                    },
                  ),
                ),
                Expanded(
                  child: _PrivacySegment(
                    label: 'Privat (Kode)',
                    active: _privacy == NobarRoomPrivacy.privateCode,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _privacy = NobarRoomPrivacy.privateCode);
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: LeviathanColors.surfaceCard.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.08),
              ),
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
                    _privacy == NobarRoomPrivacy.privateCode
                        ? 'Kode unik 6 karakter dibuat otomatis oleh server. Room privat tidak muncul di daftar publik dan hanya bisa dimasuki lewat kode.'
                        : 'Kode unik 6 karakter dibuat otomatis oleh server. Hanya Host yang dapat mengontrol play, pause, seek & ganti episode.',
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
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pop(
                  NobarCreateSelection(
                    anime: anime,
                    episodeNumber: _selectedEpisode,
                    roomName: _roomNameCtrl.text.trim(),
                    privacy: _privacy,
                  ),
                );
              },
              style: FilledButton.styleFrom(
                backgroundColor: LeviathanColors.primaryPurple,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
              ),
              child: const Text(
                'Mulai Nobar Sekarang',
                style: TextStyle(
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

class _PrivacySegment extends StatelessWidget {
  const _PrivacySegment({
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
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: active ? LeviathanColors.primaryPurple : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Center(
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
  }
}

class PickedNobarAnime {
  const PickedNobarAnime({
    required this.anime,
    required this.episodeNumber,
  });

  final AnimeItem anime;
  final int episodeNumber;
}

/// Liquid Glass bottom sheet (`Overlay / Pilih Anime Nobar`) allowing the Host
/// to pick from recent watch history, saved bookmarks, or trending anime.
Future<PickedNobarAnime?> showPickNobarAnimeSheet(
  BuildContext context, {
  required AnimeItem initialAnime,
  required int initialEpisode,
}) {
  return showLeviathanGlassSheet<PickedNobarAnime>(
    context: context,
    maxWidth: 440,
    builder: (sheetContext) {
      return _PickNobarAnimeSheetBody(
        initialAnime: initialAnime,
        initialEpisode: initialEpisode,
      );
    },
  );
}

enum _PickAnimeSource { recent, saved, trending }

class _PickNobarAnimeSheetBody extends ConsumerStatefulWidget {
  const _PickNobarAnimeSheetBody({
    required this.initialAnime,
    required this.initialEpisode,
  });

  final AnimeItem initialAnime;
  final int initialEpisode;

  @override
  ConsumerState<_PickNobarAnimeSheetBody> createState() =>
      _PickNobarAnimeSheetBodyState();
}

class _PickNobarAnimeSheetBodyState
    extends ConsumerState<_PickNobarAnimeSheetBody> {
  final TextEditingController _searchCtrl = TextEditingController();
  _PickAnimeSource _source = _PickAnimeSource.recent;
  late AnimeItem _selectedAnime;
  late int _selectedEpisode;

  @override
  void initState() {
    super.initState();
    _selectedAnime = widget.initialAnime;
    _selectedEpisode = widget.initialEpisode;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<AnimeItem> _itemsForSource() {
    final home = ref.watch(homeFeedProvider).valueOrNull;
    final trending = home?.trendingWeekly ?? const <AnimeItem>[];
    final latest = home?.latestEpisodes ?? const <AnimeItem>[];
    final saved = ref.watch(savedAnimeProvider).valueOrNull ?? const [];
    final recent = ref.watch(continueWatchingProvider).valueOrNull ?? const [];

    List<AnimeItem> pool;
    switch (_source) {
      case _PickAnimeSource.recent:
        pool = recent
            .map(
              (c) => AnimeItem(
                id: c.animeId,
                title: c.title,
                posterUrl: c.posterUrl,
                bannerUrl: c.bannerUrl,
                currentEpisode: c.episodeNumber,
              ),
            )
            .toList();
        if (pool.isEmpty) pool = [...trending, ...latest];
      case _PickAnimeSource.saved:
        pool = saved
            .map(
              (s) => AnimeItem(
                id: s.id,
                title: s.title,
                posterUrl: s.posterUrl,
                type: s.type,
                status: s.status,
                rating: s.rating,
                currentEpisode: s.currentEpisode,
              ),
            )
            .toList();
        if (pool.isEmpty) pool = [...trending];
      case _PickAnimeSource.trending:
        pool = [...trending, ...latest];
    }

    final query = _searchCtrl.text.trim().toLowerCase();
    if (query.isNotEmpty) {
      pool = pool
          .where((item) => item.title.toLowerCase().contains(query))
          .toList();
    }

    final seen = <String>{};
    final deduped = <AnimeItem>[];
    for (final item in pool) {
      if (seen.add(item.id)) deduped.add(item);
      if (deduped.length >= 12) break;
    }
    return deduped;
  }

  Future<void> _pickEpisodeNumber(AnimeItem anime) async {
    final maxEp = (anime.currentEpisode ?? 12).clamp(1, 50);
    final chosen = await showLeviathanGlassSheet<int>(
      context: context,
      maxWidth: 400,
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
                title: 'Pilih Episode',
                subtitle: anime.title,
                onClose: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var ep = 1; ep <= maxEp; ep++)
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        Navigator.of(ctx).pop(ep);
                      },
                      child: Container(
                        width: 58,
                        height: 38,
                        decoration: BoxDecoration(
                          color: ep == _selectedEpisode
                              ? LeviathanColors.primaryPurple
                              : Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: ep == _selectedEpisode
                                ? Colors.white.withValues(alpha: 0.25)
                                : Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Center(
                          child: Text(
                            '$ep',
                            style: TextStyle(
                              color: ep == _selectedEpisode
                                  ? Colors.white
                                  : LeviathanColors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
    if (chosen != null && mounted) {
      setState(() => _selectedEpisode = chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _itemsForSource();

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        18,
        10,
        18,
        18 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const LeviathanGlassSheetGrabber(),
          const SizedBox(height: 12),
          LeviathanGlassSheetHeader(
            title: 'Pilih Anime Nobar',
            subtitle: 'Cari judul atau pilih dari riwayat terakhirmu',
            onClose: () => Navigator.of(context).pop(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(
              color: LeviathanColors.textPrimary,
              fontSize: 13.5,
            ),
            decoration: InputDecoration(
              hintText: 'Cari judul anime atau movie...',
              hintStyle: const TextStyle(
                color: LeviathanColors.textMuted,
                fontSize: 13,
              ),
              prefixIcon: const Icon(
                LucideIcons.search,
                size: 16,
                color: LeviathanColors.textMuted,
              ),
              filled: true,
              fillColor: LeviathanColors.surfaceCard.withValues(alpha: 0.85),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 11,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: Colors.white.withValues(alpha: 0.09),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: Colors.white.withValues(alpha: 0.09),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(
                  color: LeviathanColors.accentPurple,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _SourceChip(
                  label: 'Terakhir Ditonton',
                  active: _source == _PickAnimeSource.recent,
                  onTap: () => setState(() => _source = _PickAnimeSource.recent),
                ),
                const SizedBox(width: 8),
                _SourceChip(
                  label: 'Tersimpan',
                  active: _source == _PickAnimeSource.saved,
                  onTap: () => setState(() => _source = _PickAnimeSource.saved),
                ),
                const SizedBox(width: 8),
                _SourceChip(
                  label: 'Trending',
                  active: _source == _PickAnimeSource.trending,
                  onTap: () =>
                      setState(() => _source = _PickAnimeSource.trending),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 248),
            child: items.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text(
                        'Judul tidak ditemukan',
                        style: TextStyle(
                          color: LeviathanColors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final isSelected = item.id == _selectedAnime.id;
                      final epNum = isSelected
                          ? _selectedEpisode
                          : (item.currentEpisode ?? 1).clamp(1, 9999);
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _selectedAnime = item;
                            _selectedEpisode =
                                (item.currentEpisode ?? 1).clamp(1, 9999);
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? LeviathanColors.primaryPurple
                                    .withValues(alpha: 0.16)
                                : LeviathanColors.surfaceCard
                                    .withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected
                                  ? LeviathanColors.primaryPurple
                                      .withValues(alpha: 0.55)
                                  : Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(9),
                                child: SizedBox(
                                  width: 38,
                                  height: 50,
                                  child: LeviathanArtwork(
                                    imageUrl: item.posterUrl,
                                    assetPath: item.assetPoster,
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
                                      item.title,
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
                                      isSelected
                                          ? 'Episode $epNum · Sub Indo'
                                          : '${item.status} · Terakhir di EP $epNum',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isSelected
                                            ? LeviathanColors.accentPurple
                                            : LeviathanColors.textMuted,
                                        fontSize: 11.5,
                                        fontWeight: isSelected
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (isSelected)
                                GestureDetector(
                                  onTap: () => _pickEpisodeNumber(item),
                                  child: Container(
                                    height: 28,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: LeviathanColors.primaryPurple,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Center(
                                      child: Text(
                                        'EP $_selectedEpisode ▾',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              else
                                const Icon(
                                  LucideIcons.chevron_right,
                                  size: 16,
                                  color: LeviathanColors.textMuted,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: FilledButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).pop(
                  PickedNobarAnime(
                    anime: _selectedAnime,
                    episodeNumber: _selectedEpisode,
                  ),
                );
              },
              style: FilledButton.styleFrom(
                backgroundColor: LeviathanColors.primaryPurple,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
              ),
              child: const Text(
                'Gunakan Episode Ini',
                style: TextStyle(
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

class _SourceChip extends StatelessWidget {
  const _SourceChip({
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
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active
              ? LeviathanColors.primaryPurple
              : LeviathanColors.surfaceCard.withValues(alpha: 0.8),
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
              fontSize: 11.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
