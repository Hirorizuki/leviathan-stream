import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/anime_detail_models.dart';
import '../../core/theme/leviathan_colors.dart';
import '../../core/widgets/leviathan_artwork.dart';
import '../../core/widgets/liquid_glass.dart';
import '../home/providers/home_providers.dart';
import '../profile/providers/profile_providers.dart';
import 'nobar_ui.dart';

class NobarPick {
  const NobarPick(this.animeId, this.title, this.poster, this.episode);
  final String animeId, title, poster;
  final AnimeEpisode episode;
}

typedef _Item = ({String id, String title, String poster, String note});

/// Sheet kaca (Liquid Glass) untuk semua sheet nobar.
Future<T?> nobarSheet<T>(
  BuildContext context,
  Widget child, {
  double maxWidth = 440,
}) => showLeviathanGlassSheet<T>(
  context: context,
  maxWidth: maxWidth,
  builder: (ctx) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
    child: child,
  ),
);

/// Sheet pilih nomor episode (grid chip).
Future<AnimeEpisode?> pickEpisode(
  BuildContext context,
  WidgetRef ref,
  String animeId,
  String title,
  int current,
) {
  final future = ref.read(leviathanRepositoryProvider).fetchAnimeDetail(animeId);
  return showLeviathanGlassSheet<AnimeEpisode>(
    context: context,
    maxWidth: 420,
    builder: (ctx) => SizedBox(
      height: MediaQuery.sizeOf(ctx).height * .6,
      child: Column(
        children: [
          const SizedBox(height: 4),
          const LeviathanGlassSheetGrabber(),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: LeviathanGlassSheetHeader(
              title: 'Pilih Episode',
              subtitle: title,
              onClose: () => Navigator.pop(ctx),
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: FutureBuilder<AnimeDetail>(
              future: future,
              builder: (fctx, snap) {
                if (snap.hasError) {
                  return const Center(
                    child: Text('Gagal memuat daftar episode.'),
                  );
                }
                if (!snap.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: LeviathanColors.accentPurple,
                    ),
                  );
                }
                final eps = [...snap.data!.episodes]
                  ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
                if (eps.isEmpty) {
                  return const Center(child: Text('Belum ada episode.'));
                }
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final ep in eps)
                        GestureDetector(
                          onTap: () => Navigator.pop(ctx, ep),
                          child: Container(
                            width: 58,
                            height: 38,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: ep.episodeNumber == current
                                  ? LeviathanColors.primaryPurple
                                  : Colors.white.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.08),
                              ),
                            ),
                            child: Text(
                              '${ep.episodeNumber}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class NobarAnimePicker extends ConsumerStatefulWidget {
  const NobarAnimePicker({super.key});
  @override
  ConsumerState<NobarAnimePicker> createState() => _NobarAnimePickerState();
}

class _NobarAnimePickerState extends ConsumerState<NobarAnimePicker> {
  int _tab = 0;
  String _query = '';
  Timer? _debounce;
  Future<List<_Item>>? _search;
  late final Future<List<_Item>> _trending = ref
      .read(leviathanRepositoryProvider)
      .fetchPopular(perPage: 20)
      .then(
        (l) => [
          for (final a in l)
            (
              id: a.id,
              title: a.title,
              poster: a.posterUrl ?? '',
              note: 'Trending',
            ),
        ],
      );

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onQuery(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      setState(() {
        _query = v.trim();
        _search = _query.isEmpty
            ? null
            : ref
                  .read(leviathanRepositoryProvider)
                  .searchAnime(query: _query)
                  .then(
                    (l) => [
                      for (final a in l)
                        (
                          id: a.id,
                          title: a.title,
                          poster: a.posterUrl ?? '',
                          note: 'Hasil cari',
                        ),
                    ],
                  );
      });
    });
  }

  Future<void> _choose(_Item it) async {
    HapticFeedback.selectionClick();
    final ep = await pickEpisode(context, ref, it.id, it.title, 0);
    if (ep == null || !mounted) return;
    Navigator.pop(context, NobarPick(it.id, it.title, it.poster, ep));
  }

  Widget _list(List<_Item> items) => items.isEmpty
      ? const Center(
          child: Text(
            'Belum ada anime. Coba cari judulnya.',
            style: TextStyle(color: LeviathanColors.textMuted, fontSize: 13),
          ),
        )
      : ListView.separated(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: items.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (_, i) => GestureDetector(
            onTap: () => _choose(items[i]),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
              decoration: BoxDecoration(
                color: LeviathanColors.surfaceCard.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: SizedBox(
                      width: 38,
                      height: 50,
                      child: LeviathanArtwork(
                        imageUrl: items[i].poster,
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
                          items[i].title,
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
                          items[i].note,
                          maxLines: 1,
                          style: const TextStyle(
                            color: LeviathanColors.textMuted,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    LucideIcons.chevron_right,
                    size: 16,
                    color: LeviathanColors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        );

  Widget _remote(Future<List<_Item>> f) => FutureBuilder<List<_Item>>(
    future: f,
    builder: (_, s) => s.hasError
        ? const Center(
            child: Text(
              'Gagal memuat. Periksa koneksi.',
              style: TextStyle(color: LeviathanColors.textMuted, fontSize: 13),
            ),
          )
        : s.connectionState != ConnectionState.done
        ? const Center(
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: LeviathanColors.accentPurple,
            ),
          )
        : _list(s.data!),
  );

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(continueWatchingProvider).valueOrNull ?? const [];
    final saved = ref.watch(savedAnimeProvider).valueOrNull ?? const [];
    final Widget body;
    if (_search != null) {
      body = _remote(_search!);
    } else if (_tab == 0) {
      body = _list([
        for (final h in history)
          (
            id: h.animeId,
            title: h.title,
            poster: h.posterUrl ?? '',
            note: 'Terakhir EP ${h.episodeNumber}',
          ),
      ]);
    } else if (_tab == 1) {
      body = _list([
        for (final s in saved)
          (id: s.id, title: s.title, poster: s.posterUrl ?? '', note: s.status),
      ]);
    } else {
      body = _remote(_trending);
    }

    final field = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
    );

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .8,
      child: Column(
        children: [
          const SizedBox(height: 4),
          const LeviathanGlassSheetGrabber(),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: LeviathanGlassSheetHeader(
              title: 'Pilih Anime Nobar',
              subtitle: 'Cari judul atau pilih dari riwayat terakhirmu',
              onClose: () => Navigator.pop(context),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: TextField(
              onChanged: _onQuery,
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
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                border: field,
                enabledBorder: field,
                focusedBorder: field.copyWith(
                  borderSide: const BorderSide(
                    color: LeviathanColors.accentPurple,
                  ),
                ),
              ),
            ),
          ),
          if (_search == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (i, label) in [
                      'Terakhir Ditonton',
                      'Tersimpan',
                      'Trending',
                    ].indexed)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: NobarPill(
                          label: label,
                          active: _tab == i,
                          height: 30,
                          onTap: () => setState(() => _tab = i),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: body,
            ),
          ),
        ],
      ),
    );
  }
}
