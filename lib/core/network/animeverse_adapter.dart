import 'dart:math';

import 'package:dio/dio.dart';

import 'animeverse_api.dart';

typedef _Json = Map<String, dynamic>;

/// Menerjemahkan kontrak `/anime/*` ke Animeverse.
/// ID diberi awalan `av` supaya ID dari sumber lama tidak salah buka.
class AnimeverseAdapter {
  final _api = AnimeverseApi();

  Future<_Json> handle(RequestOptions o) async {
    final q = o.queryParameters;
    final page = max(1, int.tryParse('${q['page']}') ?? 1);
    final term = '${q['q'] ?? ''}'.trim();
    final id = '${q['id'] ?? ''}';

    if (o.path.startsWith('/anime/genre/')) {
      final genre = _slug(o.path.substring('/anime/genre/'.length));
      return _page('/series', {'genre': genre}, page);
    }
    switch (o.path) {
      case '/anime/hero':
        final list = _rows(await _api.get('/series/trending')).take(8);
        return {
          'data': [
            for (final s in list) {..._item(s), 'banner': s['cover']},
          ],
        };
      case '/anime/popular':
        return _page('/series/trending', {}, page);
      case '/anime/latest':
        return _page('/series/ongoing', {}, page);
      case '/anime/movies':
        return _page('/series/movie', {}, page);
      case '/anime/search' || '/anime/suggest':
        if (term.isEmpty) return _paged([], false);
        return _page('/series', {'search': term}, page);
      case '/anime/donghua' || '/anime/upcoming':
        return _paged([], false);
      case '/anime/schedule':
        return _schedule('${q['day'] ?? 'senin'}');
      case '/anime/detail':
        return _detail(o, id);
      case '/anime/similar':
        return _similar(o, id, int.tryParse('${q['limit']}') ?? 6);
      case '/anime/episode':
        return _stream(o, id);
    }
    throw _notFound(o, 'Endpoint tidak didukung.');
  }

  Future<_Json> _page(String path, _Json query, int page) async {
    final list = _rows(await _api.get(path, {...query, 'page': page}));
    if (page > 1) {
      // Server yang mengabaikan `page` akan mengulang halaman pertama.
      final first = _rows(await _api.get(path, {...query, 'page': 1}));
      if (first.firstOrNull?['id'] == list.firstOrNull?['id']) {
        return _paged([], false);
      }
    }
    return _paged(list, list.isNotEmpty);
  }

  String _seriesId(RequestOptions o, String id) =>
      RegExp(r'^av(\d+)$').firstMatch(id)?.group(1) ??
      (throw _notFound(o, 'Anime tidak ditemukan.'));

  Future<_Json> _series(RequestOptions o, String seriesId) async {
    final raw = await _api.get('/series/$seriesId');
    final s = raw is List ? raw.firstOrNull : raw;
    if (s is! Map) throw _notFound(o, 'Anime tidak ditemukan.');
    return _Json.from(s);
  }

  /// Nomor integer unik; label seperti "12.5" diberi nomor setelah terbesar.
  Future<List<(int, _Json)>> _episodes(String seriesId) async {
    final list = _rows(await _api.get('/episodes', {'series_id': seriesId}));
    double value(_Json e) =>
        double.tryParse('${e['episode']}') ?? double.infinity;
    int order(_Json e) => int.tryParse('${e['id']}') ?? 0;
    list.sort((a, b) {
      final byNumber = value(a).compareTo(value(b));
      return byNumber != 0 ? byNumber : order(a).compareTo(order(b));
    });
    var next = list
        .map(value)
        .where((v) => v.isFinite)
        .fold<int>(0, (m, v) => max(m, v.floor()));
    final used = <int>{};
    final out = <(int, _Json)>[];
    for (final episode in list) {
      final v = value(episode);
      final whole = v.isFinite && v > 0 && v == v.truncateToDouble();
      final number = whole && !used.contains(v.toInt()) ? v.toInt() : ++next;
      used.add(number);
      out.add((number, episode));
    }
    return out..sort((a, b) => a.$1.compareTo(b.$1));
  }

  Future<_Json> _detail(RequestOptions o, String id) async {
    final seriesId = _seriesId(o, id);
    final s = await _series(o, seriesId);
    final episodes = await _episodes(seriesId);
    return {
      'data': {
        ..._item({...s, 'id': seriesId}),
        'banner': s['cover'],
        // Nama field sinopsis belum terverifikasi.
        'synopsis': s['sinopsis'] ?? s['synopsis'] ?? s['description'],
        'studio': s['studio'],
        'episodes': [
          for (final (number, e) in episodes)
            {
              'episode_number': number,
              'episode_id': 'av$seriesId-ep-$number',
              'title': 'Episode ${e['episode']}',
            },
        ],
        'relations': <_Json>[],
      },
    };
  }

  Future<_Json> _similar(RequestOptions o, String id, int limit) async {
    final seriesId = _seriesId(o, id);
    final genres = (await _series(o, seriesId))['genre'];
    if (genres is! List || genres.isEmpty) return _paged([], false);
    final list = _rows(
      await _api.get('/series', {'genre': _slug('${genres.first}')}),
    );
    return _paged(
      list.where((s) => '${s['id']}' != seriesId).take(limit).toList(),
      false,
    );
  }

  Future<_Json> _stream(RequestOptions o, String episodeId) async {
    final match = RegExp(r'^(av\d+)-ep-(\d+)$').firstMatch(episodeId);
    if (match == null) throw _notFound(o, 'ID episode tidak dikenal.');
    final wanted = int.parse(match.group(2)!);
    final episodes = await _episodes(_seriesId(o, match.group(1)!));
    final found = episodes.where((e) => e.$1 == wanted).firstOrNull?.$2;

    final seen = <String>{};
    final servers = <_Json>[];
    for (final group in _rows(found?['stream'])) {
      for (final video in _rows(group['video_data'])) {
        final url = video['data'];
        if (url is! String || !url.startsWith('https://') || !seen.add(url)) {
          continue;
        }
        servers.add({
          'server': Uri.tryParse(url)?.host ?? 'Server',
          'quality': video['reso'] ?? group['reso'],
          'url': url,
          'download_url': url,
          'type': url.contains('.m3u8')
              ? 'application/vnd.apple.mpegurl'
              : 'video/mp4',
        });
      }
    }
    if (servers.isEmpty) throw _notFound(o, 'Sumber stream belum tersedia.');
    return {
      'data': {
        'episode_id': episodeId,
        'servers': servers,
        'subtitles': <_Json>[],
      },
    };
  }

  /// Jam tayang (WIB) dari AniList, dicocokkan ke katalog lewat judul.
  Future<_Json> _schedule(String day) async {
    const days = [
      'senin', 'selasa', 'rabu', 'kamis', 'jumat', 'sabtu', 'minggu', //
    ];
    final wanted = days.indexOf(_slug(day).replaceAll('-', '')) + 1;
    if (wanted == 0) return {'data': {'items': <_Json>[]}};

    const wib = Duration(hours: 7);
    final now = DateTime.now().toUtc().add(wib);
    final date = DateTime.utc(now.year, now.month, now.day)
        .add(Duration(days: (wanted - now.weekday + 7) % 7));
    final from = date.subtract(wib).millisecondsSinceEpoch ~/ 1000;

    final dio = Dio(BaseOptions(receiveTimeout: const Duration(seconds: 10)));
    final aired = <_Json>[];
    for (var page = 1; page <= 5; page++) {
      final res = await dio.post<dynamic>(
        'https://graphql.anilist.co',
        data: {
          'query': r'query($from:Int,$to:Int,$page:Int){Page(page:$page,perPage:50)'
              r'{pageInfo{hasNextPage}airingSchedules(airingAt_greater:$from,'
              r'airingAt_lesser:$to,sort:TIME){airingAt episode '
              r'media{isAdult title{romaji english}synonyms}}}}',
          'variables': {'from': from - 1, 'to': from + 86400, 'page': page},
        },
      );
      final result = res.data['data']['Page'] as Map;
      aired.addAll(_rows(result['airingSchedules']));
      if (result['pageInfo']['hasNextPage'] != true) break;
    }

    String key(Object? t) =>
        '${t ?? ''}'.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final catalog = {
      for (final s in _rows(await _api.get('/anime-list'))) key(s['judul']): s,
    }..remove('');

    final items = <_Json>[];
    for (final entry in aired) {
      final media = entry['media'] as Map;
      if (media['isAdult'] == true) continue;
      final titles = [
        media['title']['romaji'],
        media['title']['english'],
        ...(media['synonyms'] as List? ?? const []),
      ];
      final found = titles.map((t) => catalog[key(t)]).nonNulls.firstOrNull;
      if (found == null || found['id'] == null) continue;
      final time = DateTime.fromMillisecondsSinceEpoch(
        (entry['airingAt'] as int) * 1000,
        isUtc: true,
      ).add(wib);
      items.add({
        ..._item(found),
        'episode': entry['episode'],
        'air_time': '${'${time.hour}'.padLeft(2, '0')}:'
            '${'${time.minute}'.padLeft(2, '0')}',
      });
    }
    return {'data': {'items': items}};
  }

  _Json _item(_Json s) => {
        'id': 'av${s['id']}',
        'title': s['judul'],
        'poster': s['cover'],
        'rating': (double.tryParse('${s['score']}') ?? 0) > 0
            ? '${s['score']}'
            : null,
        'type': s['type'],
        'status': s['status'] ?? '-',
        'genres': s['genre'] is List ? s['genre'] : <String>[],
      };

  _Json _paged(List<_Json> list, bool hasNext) => {
        'data': [
          for (final s in list)
            if (s['id'] != null) _item(s),
        ],
        'pagination': {'has_next': hasNext},
      };

  static List<_Json> _rows(dynamic v) {
    final list = v is Map ? v['data'] : v;
    return list is List
        ? list.whereType<Map>().map(_Json.from).toList()
        : <_Json>[];
  }

  static String _slug(String v) => v
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  static DioException _notFound(RequestOptions o, String message) =>
      DioException(
        requestOptions: o,
        response: Response<dynamic>(requestOptions: o, statusCode: 404),
        type: DioExceptionType.badResponse,
        message: message,
      );
}
