import 'dart:math';

import 'package:dio/dio.dart';

import '../config/app_config.dart';
import 'animein_api.dart';

typedef _Json = Map<String, dynamic>;

/// Adapts Animein's documented contract to the stable `/anime/*` contract
/// consumed by the existing Leviathan repositories and screens.
class AnimeinAdapter {
  /// Page size of the `explore/*` endpoints.
  static const int _explorePageSize = 60;

  final AnimeinApi _api = AnimeinApi.instance;

  Future<_Json> handle(RequestOptions o) async {
    final q = o.queryParameters;
    final page = max(1, int.tryParse('${q['page']}') ?? 1);
    final term = '${q['q'] ?? ''}'.trim();
    final id = '${q['id'] ?? ''}'.trim();

    if (o.path.startsWith('/anime/genre/')) {
      final slug = _slug(o.path.substring('/anime/genre/'.length));
      final genres = _rows(await _api.genres());
      final genre = genres.where((g) => _slug('${g['name']}') == slug || '${g['id']}' == slug).firstOrNull;
      if (genre == null) return _paged([], false);
      final rows = _rows(await _api.byGenre('${genre['id']}', page: page));
      return _paged(rows, rows.length >= _explorePageSize);
    }

    switch (o.path) {
      case '/anime/hero':
        final home = await _api.home(limit: 12);
        final slider = _rows(home['slider']);
        final hot = _rows(home['hot']);
        final candidates = [
          ...hot,
          ..._rows(home['new']),
          ..._rows(home['today']),
          ..._rows(home['popular']),
        ];
        final slides = slider.map((s) {
          final link = '${s['link'] ?? ''}';
          final linkId = RegExp(r'\d+').firstMatch(link)?.group(0);
          final match = candidates.where((m) => '${m['id']}' == linkId).firstOrNull ??
              candidates.where((m) => '${m['id']}' == '${s['id']}').firstOrNull;
          if (match == null) return <String, dynamic>{};
          return {..._item(match), 'banner': _asset(s['image'] ?? match['image_cover'] ?? match['image_poster'])};
        }).where((s) => '${s['id'] ?? ''}'.isNotEmpty).toList();
        final result = slides.isNotEmpty ? slides : hot.take(8).map(_item).toList();
        return {'data': result};
      case '/anime/popular':
        // home/popular has no paging; the all-time catalog uses explore by views.
        if (q['period'] == 'all') {
          final rows = _rows(await _api.movies(sort: 'views', page: page));
          return _paged(rows, rows.length >= _explorePageSize);
        }
        return _paged(page > 1 ? [] : _rows(await _api.popular(limit: 30)), false);
      case '/anime/latest':
        final rows = _rows(await _api.latestEpisodes(page: page, limit: 30));
        return _paged(rows, rows.isNotEmpty);
      case '/anime/movies':
        final rows = _rows(await _api.byType('MOVIE', page: page));
        return _paged(rows, rows.length >= _explorePageSize);
      case '/anime/search':
      case '/anime/suggest':
        if (term.isEmpty) return _paged([], false);
        final rows = _rows(await _api.movies(keyword: term, page: page));
        return _paged(rows, rows.length >= _explorePageSize);
      case '/anime/donghua':
        final rows = _rows(await _api.movies(page: page));
        final filtered = rows.where((m) => '${m['type']}'.toLowerCase().contains('donghua')).toList();
        return _paged(filtered, filtered.length >= 20);
      case '/anime/upcoming':
        final home = await _api.home(limit: 30);
        return _paged(_rows(home['waiting']), false);
      case '/anime/schedule':
        return _schedule('${q['day'] ?? 'senin'}', page);
      case '/anime/detail':
        return _detail(o, id);
      case '/anime/similar':
        return _similar(o, id, int.tryParse('${q['limit']}') ?? 6);
      case '/anime/episode':
        return _stream(o, id);
    }
    throw _notFound(o, 'Endpoint tidak didukung.');
  }

  Future<_Json> _detail(RequestOptions o, String id) async {
    final movieId = _sourceId(o, id);
    final movie = await _api.movie(movieId);
    if (movie == null) throw _notFound(o, 'Anime tidak ditemukan.');
    final episodes = await _api.allEpisodes(movieId);
    final normalizedEpisodes = <_Json>[];
    for (var i = 0; i < episodes.length; i++) {
      final e = episodes[i];
      final rawId = '${e['id'] ?? ''}';
      if (rawId.isEmpty) continue;
      normalizedEpisodes.add({
        'episode_number': _int(e['index']) ?? i + 1,
        'episode_id': 'ai-ep-$rawId',
        'title': e['title'] ?? 'Episode ${e['index'] ?? i + 1}',
        'released_at': e['key_time'],
        'thumbnail': _asset(e['image']),
      });
    }
    return {
      'data': {
        ..._item(movie),
        'synopsis': movie['synopsis'],
        'studio': movie['studio'],
        'banner': _asset(movie['image_cover'] ?? movie['image_poster']),
        'episodes': normalizedEpisodes,
        'relations': <_Json>[],
      },
    };
  }

  Future<_Json> _similar(RequestOptions o, String id, int limit) async {
    final movieId = _sourceId(o, id);
    final movie = await _api.movie(movieId);
    if (movie == null) return _paged([], false);
    final firstGenre = _genreNames(movie['genre']).firstOrNull;
    if (firstGenre == null) return _paged([], false);
    final allGenres = _rows(await _api.genres());
    final genre = allGenres.where((g) => '${g['name']}'.toLowerCase() == firstGenre.toLowerCase()).firstOrNull;
    if (genre == null) return _paged([], false);
    final list = _rows(await _api.byGenre('${genre['id']}'))
        .where((m) => '${m['id']}' != movieId).take(limit).toList();
    return _paged(list, false);
  }

  Future<_Json> _stream(RequestOptions o, String id) async {
    final match = RegExp(r'^ai-ep-(.+)$').firstMatch(id);
    if (match == null) throw _notFound(o, 'ID episode tidak dikenal.');
    final result = await _api.stream(match.group(1)!);
    final rawServers = _rows(result['server']);
    final servers = <_Json>[];
    final seen = <String>{};
    for (final source in rawServers) {
      final url = '${source['url'] ?? source['video_url'] ?? source['play_url'] ?? source['link'] ?? source['data'] ?? source['src'] ?? ''}'.trim();
      if (!url.startsWith('https://') || !seen.add(url)) continue;
      final quality = source['quality'] ?? source['resolution'] ?? source['reso'] ?? source['name'] ?? source['label'] ?? source['title'];
      servers.add({
        ...source,
        'server': source['name'] ?? source['server'] ?? source['host'] ?? 'Animein',
        'quality': quality,
        'url': url,
        'download_url': source['download_url'] ?? url,
        'type': source['type'] ?? (url.toLowerCase().contains('.m3u8') ? 'application/vnd.apple.mpegurl' : 'video/mp4'),
      });
    }
    if (servers.isEmpty) throw _notFound(o, 'Animein tidak mengembalikan tautan video.');
    return {
      'data': {
        'episode_id': id,
        'title': result['episode'] is Map ? result['episode']['title'] : null,
        'servers': servers,
        'subtitles': result['subtitles'] ?? <_Json>[],
        'episode': result['episode'],
        'episode_next': result['episode_next'],
      },
    };
  }

  Future<_Json> _schedule(String day, int page) async {
    const days = ['senin', 'selasa', 'rabu', 'kamis', 'jumat', 'sabtu', 'minggu'];
    final normalized = _slug(day).replaceAll('-', '');
    final index = days.indexOf(normalized);
    if (index < 0) return {'data': {'items': <_Json>[]}};
    final rows = _rows(await _api.schedule(days[index].toUpperCase(), page: page));
    final items = rows.map((m) {
      final mapped = _item(m);
      final time = m['time'] ?? m['air_time'] ?? m['schedule_time'] ?? m['airing_time'] ?? m['release_time'] ?? m['time_start'] ?? m['key_time'];
      return {
        ...mapped,
        'episode': _int(m['episode'] ?? m['index'] ?? m['last_episode']),
        'air_time': _formatTime(time),
        'status_today': m['is_aired'] == true || m['status_today'] == 'aired' ? 'aired' : 'upcoming',
      };
    }).toList();
    return {'data': {'items': items}};
  }

  String _formatTime(dynamic value) {
    if (value == null) return '';
    final raw = '$value'.trim();
    final match = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(raw);
    if (match != null) return '${match.group(1)!.padLeft(2, '0')}:${match.group(2)}';
    final epoch = int.tryParse(raw);
    if (epoch != null && epoch > 0) {
      final dt = DateTime.fromMillisecondsSinceEpoch(epoch > 9999999999 ? epoch : epoch * 1000, isUtc: true).add(const Duration(hours: 7));
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    }
    return '';
  }

  String _sourceId(RequestOptions o, String id) {
    final match = RegExp(r'^ai(\d+)$').firstMatch(id);
    if (match != null) return match.group(1)!;
    if (RegExp(r'^\d+$').hasMatch(id)) return id;
    throw _notFound(o, 'ID anime tidak dikenal.');
  }

  _Json _item(_Json m) {
    final id = '${m['id'] ?? ''}';
    return {
      'id': 'ai$id',
      'title': m['title'] ?? 'Tanpa Judul',
      'poster': _asset(m['image_poster'] ?? m['image'] ?? m['poster']),
      'banner': _asset(m['image_cover'] ?? m['image_poster'] ?? m['image']),
      'rating': m['rating'] ?? m['score'],
      // The UI labels serial anime 'TV'; Animein calls it SERIES.
      'type': m['type'] == 'SERIES' ? 'TV' : m['type'] ?? 'TV',
      'status': m['status'] ?? 'Unknown',
      'genres': _genreNames(m['genre']),
      'views': _int(m['views']) ?? 0,
      'favorites': _int(m['favorites']) ?? 0,
      'current_episode': _int(m['last_episode'] ?? m['episode']),
      'synopsis': m['synopsis'],
      'year': m['year'],
      'studio': m['studio'],
    };
  }

  /// `genre` may arrive as a list (of names or objects) or a comma string.
  static List<String> _genreNames(dynamic genre) {
    final values = genre is List
        ? genre.map((g) => g is Map ? '${g['name'] ?? ''}' : '$g')
        : '${genre ?? ''}'.split(',');
    return values.map((g) => g.trim()).where((g) => g.isNotEmpty).toList();
  }

  /// Resolves relative image paths against the Animein asset host.
  static String? _asset(dynamic value) {
    final path = '${value ?? ''}'.trim();
    if (path.isEmpty) return null;
    return Uri.parse(AppConfig.animeinAssetBaseUrl).resolve(path).toString();
  }

  _Json _paged(List<_Json> rows, bool hasNext) => {
    'data': [for (final row in rows) if ('${row['id'] ?? ''}'.isNotEmpty) _item(row)],
    'pagination': {'has_next': hasNext},
  };

  static int? _int(dynamic value) => value is int ? value : value is num ? value.toInt() : int.tryParse('${value ?? ''}');

  static List<_Json> _rows(dynamic value) => value is List
      ? value.whereType<Map>().map(_Json.from).toList()
      : value is Map && value['data'] is List
          ? (value['data'] as List).whereType<Map>().map(_Json.from).toList()
          : <_Json>[];

  static String _slug(String value) => value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');

  static DioException _notFound(RequestOptions o, String message) => DioException(
    requestOptions: o,
    response: Response<dynamic>(requestOptions: o, statusCode: 404),
    type: DioExceptionType.badResponse,
    message: message,
  );
}
