import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/anime_detail_models.dart';
import '../../core/theme/leviathan_colors.dart';
import '../home/providers/home_providers.dart';
import '../profile/providers/profile_providers.dart';

class NobarPick {
  const NobarPick(this.animeId, this.title, this.poster, this.episode);
  final String animeId, title, poster;
  final AnimeEpisode episode;
}

typedef _Item = ({String id, String title, String poster, String note});

Future<T?> nobarSheet<T>(BuildContext context, Widget child) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: LeviathanColors.surfaceSheet,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: child,
      ),
    );

/// Grid nomor episode.
Future<AnimeEpisode?> pickEpisode(
  BuildContext context,
  WidgetRef ref,
  String animeId,
  String title,
  int current,
) async {
  final future = ref
      .read(leviathanRepositoryProvider)
      .fetchAnimeDetail(animeId);
  return nobarSheet<AnimeEpisode>(
    context,
    SizedBox(
      height: MediaQuery.sizeOf(context).height * .6,
      child: FutureBuilder<AnimeDetail>(
        future: future,
        builder: (ctx, snap) {
          if (snap.hasError) {
            return const Center(child: Text('Gagal memuat daftar episode.'));
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final eps = [...snap.data!.episodes]
            ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
          if (eps.isEmpty) {
            return const Center(child: Text('Belum ada episode.'));
          }
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  'Pilih episode · $title',
                  maxLines: 2,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.all(20),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 72,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                  ),
                  itemCount: eps.length,
                  itemBuilder: (_, i) => Material(
                    color: eps[i].episodeNumber == current
                        ? LeviathanColors.primaryPurple
                        : LeviathanColors.surfacePill,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => Navigator.pop(ctx, eps[i]),
                      child: Center(child: Text('${eps[i].episodeNumber}')),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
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
    final ep = await pickEpisode(context, ref, it.id, it.title, 0);
    if (ep == null || !mounted) return;
    Navigator.pop(context, NobarPick(it.id, it.title, it.poster, ep));
  }

  Widget _list(List<_Item> items) => items.isEmpty
      ? const Center(child: Text('Belum ada anime. Coba cari judulnya.'))
      : ListView.builder(
          itemCount: items.length,
          itemBuilder: (_, i) => ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(
                items[i].poster,
                width: 40,
                height: 56,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const SizedBox(width: 40, child: Icon(Icons.movie)),
              ),
            ),
            title: Text(
              items[i].title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(items[i].note),
            onTap: () => _choose(items[i]),
          ),
        );

  Widget _remote(Future<List<_Item>> f) => FutureBuilder<List<_Item>>(
    future: f,
    builder: (_, s) => s.hasError
        ? const Center(child: Text('Gagal memuat. Periksa koneksi.'))
        : s.connectionState != ConnectionState.done
        ? const Center(child: CircularProgressIndicator())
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
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: _onQuery,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Cari judul anime atau movie...',
              ),
            ),
          ),
          if (_search == null)
            Padding(
              padding: const EdgeInsets.all(10),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final (i, label) in [
                    'Terakhir ditonton',
                    'Tersimpan',
                    'Trending',
                  ].indexed)
                    ChoiceChip(
                      label: Text(label),
                      selected: _tab == i,
                      onSelected: (_) => setState(() => _tab = i),
                    ),
                ],
              ),
            ),
          Expanded(child: body),
        ],
      ),
    );
  }
}
