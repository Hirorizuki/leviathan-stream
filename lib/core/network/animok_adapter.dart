import 'package:dio/dio.dart';

import 'animok_api.dart';

typedef _Json = Map<String, dynamic>;

/// Translates the app's `/anime/*` contract into Animok v3 calls, so the
/// repository, models and UI keep working with the same response shapes.
class AnimokAdapter {
  AnimokAdapter([AnimokApi? api]) : _api = api ?? AnimokApi();

  final AnimokApi _api;

  static const int _listPageSize = 45;
  static const int _pageSize = 24;
  static const int _movieGenreLimit = 12;

  Future<_Json> handle(RequestOptions options) async {
    final path = options.path;
    final query = options.queryParameters;
    final page = _int(query['page']) ?? 1;
    final id = _text(query['id']) ?? '';
    final term = _text(query['q']) ?? '';

    switch (path) {
      case '/anime/popular':
        return _popular(page);
      case '/anime/latest':
        return _catalog(page);
      case '/anime/movies':
        return _movies(page);
      case '/anime/donghua':
        return _byGenre('donghua', page);
      case '/anime/upcoming':
        return _upcoming(page);
      case '/anime/schedule':
        return _schedule(_text(query['day']) ?? 'senin');
      case '/anime/search':
        return _search(term, page);
      case '/anime/suggest':
        return _search(term, 1);
      case '/anime/detail':
        return _detail(options, id);
      case '/anime/similar':
        return _similar(options, id, _int(query['limit']) ?? 6);
      case '/anime/episode':
        return _episode(options, id);
    }
    if (path.startsWith('/anime/genre/')) {
      return _byGenre(path.substring('/anime/genre/'.length), page);
    }
    throw _notFound(options, 'Endpoint tidak didukung: $path');
  }

  // ---------------------------------------------------------------- catalog

  /// Animok has no popularity ranking: a catalog page re-ordered by score.
  Future<_Json> _popular(int page) async {
    final raw = await _api.get('/content/list', <String, dynamic>{'page': page});
    final posters = _maps(_map(raw)['data']);
    posters.sort((a, b) => _score(b).compareTo(_score(a)));
    return _paged(posters, posters.length == _listPageSize);
  }

  Future<_Json> _catalog(int page) async {
    final raw = await _api.get('/content/list', <String, dynamic>{'page': page});
    final posters = _maps(_map(raw)['data']);
    return _paged(posters, posters.length == _listPageSize);
  }

  /// `/content/list` only holds series, so movies are collected from genre
  /// pages (plus the home sections on page 1). The genre each movie came from
  /// is kept so the genre tabs can filter on it.
  Future<_Json> _movies(int page) async {
    const preferred = <String>['movie', 'action', 'drama', 'thriller', 'sci-fi'];
    final genres = _maps(await _api.get('/content/genres'))
        .where((g) => g['adult'] != true)
        .toList();
    String name(_Json g) => _text(g['title'] ?? g['name']) ?? '';
    int rank(_Json g) {
      final i = preferred.indexOf(_slug(name(g)));
      return i < 0 ? preferred.length : i;
    }

    genres.sort((a, b) => rank(a).compareTo(rank(b)));
    final picked = genres.take(_movieGenreLimit).toList();

    final movies = <String, _Json>{};
    void collect(dynamic posters, [String? genre]) {
      for (final poster in _maps(posters)) {
        if (_text(poster['type']) != 'movie' || poster['id'] == null) continue;
        final entry = movies.putIfAbsent(
          '${poster['id']}',
          () => <String, dynamic>{...poster, 'genres': <String>[]},
        );
        final tags = entry['genres'] as List<String>;
        if (genre != null && !tags.contains(genre)) tags.add(genre);
      }
    }

    var hasNext = false;
    var succeeded = 0;
    for (var i = 0; i < picked.length; i += 4) {
      await Future.wait(<Future<void>>[
        for (final genre in picked.skip(i).take(4))
          () async {
            try {
              final posters = _maps(
                await _api.get('/content/genre', <String, dynamic>{
                  'id': genre['id'],
                  'page': page,
                }),
              );
              succeeded++;
              if (posters.length == _pageSize) hasNext = true;
              collect(posters, name(genre));
            } on DioException {
              // One broken genre must not empty the whole catalog.
            }
          }(),
      ]);
    }

    if (page == 1) {
      try {
        final home = _map(await _api.get('/content/home'));
        for (final key in const <String>['list', 'genres', 'custom_lists']) {
          for (final section in _maps(home[key])) {
            collect(section['posters'] ?? section['items']);
          }
        }
        succeeded++;
      } on DioException {
        if (succeeded == 0) rethrow;
      }
    }
    if (succeeded == 0) {
      throw DioException(
        requestOptions: RequestOptions(path: '/content/genre'),
        type: DioExceptionType.connectionError,
        message: 'Katalog movie gagal dimuat.',
      );
    }
    return _paged(movies.values.toList(), hasNext);
  }

  Future<_Json> _byGenre(String slug, int page) async {
    final genres = _maps(await _api.get('/content/genres'));
    final wanted = _slug(slug);
    for (final genre in genres) {
      if (_slug(_text(genre['title'] ?? genre['name']) ?? '') != wanted) {
        continue;
      }
      final posters = _maps(
        await _api.get('/content/genre', <String, dynamic>{
          'id': genre['id'],
          'page': page,
        }),
      );
      return _paged(posters, posters.length == _pageSize);
    }
    return _paged(const <_Json>[], false);
  }

  Future<_Json> _upcoming(int page) async {
    if (page > 1) return _paged(const <_Json>[], false);
    final section = _map(_map(await _api.get('/content/home'))['upcoming']);
    return _paged(_maps(section['posters'] ?? section['items']), false);
  }

  Future<_Json> _search(String term, int page) async {
    final posters = _maps(
      await _api.get('/content/search', <String, dynamic>{
        'q': term,
        'page': page,
      }),
    );
    return _paged(posters, posters.length == _pageSize);
  }

  Future<_Json> _schedule(String day) async {
    final posters = <_Json>[];
    final seen = <String>{};
    for (var page = 1; page <= 10; page++) {
      final batch = _maps(
        await _api.get('/content/jadwal', <String, dynamic>{
          'day': day,
          'page': page,
        }),
      );
      for (final poster in batch) {
        if (seen.add('${poster['id']}')) posters.add(poster);
      }
      if (batch.length < _pageSize) break;
    }
    return <String, dynamic>{
      'data': <String, dynamic>{
        'items': <_Json>[
          for (final poster in posters)
            <String, dynamic>{..._item(poster), 'air_time': 'TBA'},
        ],
      },
    };
  }

  // ----------------------------------------------------------------- detail

  Future<_Json> _detailPayload(RequestOptions options, String id) async {
    final posterId = int.tryParse(id);
    if (posterId == null || posterId <= 0) {
      throw _notFound(options, 'ID anime tidak dikenal: $id');
    }
    final raw = await _api.get('/content/details', <String, dynamic>{
      'id': posterId,
    });
    final detail = _map(_map(raw)['data']);
    if (detail['poster'] is! Map) {
      throw _notFound(options, 'Anime tidak ditemukan.');
    }
    return detail;
  }

  Future<_Json> _detail(RequestOptions options, String id) async {
    final detail = await _detailPayload(options, id);
    final poster = _map(detail['poster']);
    final genres = <String>[
      for (final genre in _maps(detail['genres']))
        if (_text(genre['title'] ?? genre['name']) != null)
          _text(genre['title'] ?? genre['name'])!,
    ];

    return <String, dynamic>{
      'data': <String, dynamic>{
        'id': id,
        'title': poster['title'],
        'synopsis': poster['description'],
        'poster': poster['poster_url'] ?? poster['image'],
        'banner': poster['cover_url'] ?? poster['cover_url_desktop'],
        'rating': _rating(poster['imdb']) ?? _rating(poster['rating']),
        'type': _typeName(poster['type']),
        'status': _status(poster['label']),
        'duration': poster['duration'],
        'season': _text(poster['year']),
        'genres': genres,
        'episodes': await _episodes(id, detail),
        'relations': const <_Json>[],
      },
    };
  }

  /// Flattens every season into one continuously numbered episode list, so
  /// episode numbers stay unique for history and next/previous navigation.
  Future<List<_Json>> _episodes(String posterId, _Json detail) async {
    final seasons = _maps(detail['seasons'])
      ..sort(
        (a, b) =>
            (_int(a['position']) ?? 0).compareTo(_int(b['position']) ?? 0),
      );

    if (seasons.isEmpty) {
      final source = _pickSource(_map(detail['movie_source']));
      if (source == null) return <_Json>[];
      return <_Json>[
        <String, dynamic>{
          'episode_number': 1,
          'episode_id': _episodeId(posterId, 1, source),
          'title': 'Movie',
          'source_url': source['url'],
        },
      ];
    }

    const batchSize = 4;
    final responses = <dynamic>[];
    for (var i = 0; i < seasons.length; i += batchSize) {
      responses.addAll(
        await Future.wait(<Future<dynamic>>[
          for (final season in seasons.skip(i).take(batchSize))
            _api.get('/content/season', <String, dynamic>{'id': season['id']}),
        ]),
      );
    }

    final out = <_Json>[];
    for (var s = 0; s < seasons.length; s++) {
      final episodes = _maps(_map(responses[s])['data']);
      // Sort by the number in the title; keep API order when it has none.
      final numbered = <(int, int, _Json)>[
        for (var i = 0; i < episodes.length; i++)
          (_titleNumber(episodes[i]['title']) ?? i + 1, i, episodes[i]),
      ]..sort((a, b) {
          final byNumber = a.$1.compareTo(b.$1);
          return byNumber != 0 ? byNumber : a.$2.compareTo(b.$2);
        });

      for (final entry in numbered) {
        final episode = entry.$3;
        final number = seasons.length == 1 ? entry.$1 : out.length + 1;
        final source = _pickSource(episode);
        final title = _text(episode['title']) ?? 'Ep ${entry.$1}';
        final seasonName = _text(seasons[s]['title']);
        out.add(<String, dynamic>{
          'episode_number': number,
          'episode_id':
              _episodeId(posterId, number, source),
          'title': seasons.length > 1 && seasonName != null
              ? '$seasonName · $title'
              : title,
          'released_at': episode['created'],
          'source_url': source?['url'],
        });
      }
    }
    return out;
  }

  /// A source for this episode/movie, preferring one with a resolvable play id.
  _Json? _pickSource(_Json node) {
    final sources = node['sources'] is List
        ? _maps(node['sources'])
        : <_Json>[if (node['url'] != null) node];
    for (final source in sources) {
      if (_playId(source['url']) != null) return source;
    }
    for (final source in sources) {
      if (_text(source['url']) != null) return source;
    }
    return null;
  }

  String _episodeId(String posterId, int number, _Json? source) =>
      _playId(source?['url']) ?? '$posterId-ep-$number';

  Future<_Json> _similar(RequestOptions options, String id, int limit) async {
    final detail = await _detailPayload(options, id);
    return _paged(_maps(detail['similar']).take(limit).toList(), false);
  }

  // ----------------------------------------------------------------- stream

  Future<_Json> _episode(RequestOptions options, String episodeId) async {
    var playId = int.tryParse(episodeId);

    // `<posterId>-ep-<n>`: built by the player/downloads, or an embed source.
    if (playId == null) {
      final match = RegExp(r'^(\d+)-ep-(\d+)$').firstMatch(episodeId);
      if (match == null) {
        throw _notFound(options, 'ID episode tidak dikenal: $episodeId');
      }
      final posterId = match.group(1)!;
      final number = int.parse(match.group(2)!);
      final detail = await _detailPayload(options, posterId);
      final entry = (await _episodes(posterId, detail))
          .where((e) => e['episode_number'] == number)
          .firstOrNull;
      if (entry == null) throw _notFound(options, 'Episode tidak ditemukan.');
      playId = int.tryParse('${entry['episode_id']}');
      if (playId == null) {
        final url = _text(entry['source_url']);
        if (url == null) {
          throw _notFound(options, 'Sumber stream belum tersedia.');
        }
        return _stream(episodeId, <_Json>[
          <String, dynamic>{'server': 'Embed', 'url': url},
        ]);
      }
    }

    final raw = _map(
      await _api.get('/stream/play', <String, dynamic>{'id': playId}),
    );
    final entry = _maps(raw['Source']).firstOrNull ?? <String, dynamic>{};
    final server = _map(entry['server']);
    final play = _map(server['play']);
    final download = _map(server['download']);

    final servers = <_Json>[];
    for (final name in <String>{...play.keys, ...download.keys}) {
      final playable = _map(play[name]);
      final downloadable = _map(download[name]);
      for (final quality in <String>{...playable.keys, ...downloadable.keys}) {
        final stream = _map(playable[quality]);
        final file = _map(downloadable[quality]);
        final url = _text(stream['url']) ?? _text(file['url']);
        if (url == null) continue;
        servers.add(<String, dynamic>{
          'server': name,
          'quality': quality,
          'url': url,
          // Fall back to the play URL so no query flag gets appended to it.
          'download_url': _text(file['url']) ?? url,
          // `play` entries are media files; the MIME hint picks the player.
          'type': url.toLowerCase().contains('.m3u8')
              ? 'application/vnd.apple.mpegurl'
              : 'video/mp4',
          'size_mb': _sizeMb(stream['size'] ?? file['size']),
        });
        // The download link lives on another host: offer it as a second
        // source so the player can fail over when the play link is rejected.
        final mirror = _text(file['url']);
        if (mirror != null && mirror != url) {
          servers.add(<String, dynamic>{
            'server': '$name (cadangan)',
            'quality': quality,
            'url': mirror,
            'download_url': mirror,
            'type': mirror.toLowerCase().contains('.m3u8')
                ? 'application/vnd.apple.mpegurl'
                : 'video/mp4',
            'size_mb': _sizeMb(file['size'] ?? stream['size']),
          });
        }
      }
    }
    if (servers.isEmpty) {
      throw _notFound(options, 'Sumber stream belum tersedia.');
    }
    return _stream(episodeId, servers, <_Json>[
      for (final sub in _map(entry['subtitles']).entries)
        if (_text(sub.value) != null)
          <String, dynamic>{'language': sub.key, 'url': _text(sub.value)},
    ]);
  }

  _Json _stream(
    String episodeId,
    List<_Json> servers, [
    List<_Json> subtitles = const <_Json>[],
  ]) =>
      <String, dynamic>{
        'data': <String, dynamic>{
          'episode_id': episodeId,
          'headers': const <String, String>{'User-Agent': AnimokApi.userAgent},
          'servers': servers,
          'subtitles': subtitles,
        },
      };

  // ---------------------------------------------------------------- mapping

  _Json _item(_Json poster) => <String, dynamic>{
        'id': '${poster['id'] ?? ''}',
        'title': poster['title'],
        'poster': poster['image'] ?? poster['poster_url'],
        'rating': _rating(poster['score']) ?? _rating(poster['rating']),
        'type': _typeName(poster['type']),
        'status': _status(poster['label']),
        if (poster['genres'] is List) 'genres': poster['genres'],
        // Only trust the sublabel as a counter when it names episodes.
        'current_episode':
            (_text(poster['sublabel'])?.toLowerCase().contains('ep') ?? false)
                ? poster['sublabel']
                : null,
      };

  _Json _paged(List<_Json> posters, bool hasNext) => <String, dynamic>{
        'data': <_Json>[
          for (final poster in posters)
            if (poster['id'] != null) _item(poster),
        ],
        'pagination': <String, dynamic>{'has_next': hasNext},
      };

  static DioException _notFound(RequestOptions options, String message) =>
      DioException(
        requestOptions: options,
        response: Response<dynamic>(requestOptions: options, statusCode: 404),
        type: DioExceptionType.badResponse,
        message: message,
      );

  static _Json _map(dynamic v) => v is Map ? _Json.from(v) : <String, dynamic>{};

  static List<_Json> _maps(dynamic v) => v is List
      ? v.whereType<Map>().map(_Json.from).toList()
      : <_Json>[];

  static String? _text(dynamic v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  static int? _int(dynamic v) =>
      v is num ? v.toInt() : int.tryParse(_text(v) ?? '');

  static double _score(_Json poster) =>
      double.tryParse('${poster['score'] ?? poster['rating'] ?? ''}') ?? 0;

  static String? _rating(dynamic v) {
    final n = double.tryParse(_text(v) ?? '');
    return (n == null || n <= 0) ? null : _text(v);
  }

  static String? _playId(dynamic url) =>
      RegExp(r'[?&]id=(\d+)').firstMatch(url?.toString() ?? '')?.group(1);

  static int? _titleNumber(dynamic title) {
    final text = title?.toString() ?? '';
    final match = RegExp(
          r'(?:episode|eps?)\s*\.?\s*(\d+)',
          caseSensitive: false,
        ).firstMatch(text) ??
        RegExp(r'^\s*(\d+)\s*$').firstMatch(text);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  static double? _sizeMb(dynamic size) {
    final match = RegExp(r'([\d.]+)\s*(GB|MB)', caseSensitive: false)
        .firstMatch(size?.toString() ?? '');
    final value = double.tryParse(match?.group(1) ?? '');
    if (value == null) return null;
    return match!.group(2)!.toUpperCase() == 'GB' ? value * 1024 : value;
  }

  static String _slug(String v) => v
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  static String _typeName(dynamic type) =>
      _text(type) == 'movie' ? 'Movie' : 'TV';

  static String _status(dynamic label) {
    switch (_text(label)) {
      case 'End':
      case 'Mov':
        return 'Completed';
      default:
        return 'Ongoing';
    }
  }
}
