// Berbasis mirainime.js by JH a.k.a Dhika — FIONY BOT. Jangan hapus kredit.
import 'dart:convert';

import 'package:dio/dio.dart';

import 'mirainime_api.dart';
import 'mirainime_parser.dart';

/// Menerjemahkan kontrak `/anime/*` aplikasi ke halaman & endpoint Mirainime.
class MirainimeAdapter {
  MirainimeAdapter([MirainimeApi? api]) : _api = api ?? MirainimeApi();

  final MirainimeApi _api;

  Future<Json> handle(RequestOptions options) async {
    final path = options.path;
    final query = options.queryParameters;
    final page = int.tryParse('${query['page'] ?? 1}') ?? 1;
    final id = '${query['id'] ?? ''}'.trim();
    final term = '${query['q'] ?? ''}'.trim();

    switch (path) {
      case '/anime/hero':
        return _hero();
      case '/anime/popular':
        return _popular('${query['period'] ?? 'trending'}', page);
      case '/anime/latest':
        return _latest(page);
      case '/anime/schedule':
        return _schedule('${query['day'] ?? 'senin'}');
      case '/anime/search':
      case '/anime/suggest':
        return _listing('anime-list', page, term: term);
      case '/anime/detail':
        return <String, dynamic>{'data': await _detail(options, id)};
      case '/anime/similar':
        return _similar(options, id, int.tryParse('${query['limit']}') ?? 6);
      case '/anime/episode':
        return _episode(options, id);
    }
    if (path.startsWith('/anime/genre/')) {
      return _listing('genre/${path.substring('/anime/genre/'.length)}', page);
    }
    throw _notFound(options, 'Endpoint tidak didukung: $path');
  }

  // ---------------------------------------------------------------- katalog

  Future<String> _home() => _api.page('/');

  Future<Json> _hero() async {
    final html = await _home();
    final seasonal = MirainimeParser.seasonalCards(html);
    final items =
        seasonal.isNotEmpty ? seasonal : MirainimeParser.episodeCards(html);
    return _paged(items.take(5).toList(), false);
  }

  /// `trending` = /search/popular, `airing`/`top` = baris beranda,
  /// `all` = katalog `/anime-list` berhalaman.
  Future<Json> _popular(String period, int page) async {
    if (period == 'all') return _listing('anime-list', page);
    if (page > 1) return _paged(const <Json>[], false);
    if (period == 'trending') {
      final items = await _trending();
      if (items.isNotEmpty) return _paged(items, false);
    }
    final heading = switch (period) {
      'airing' => 'Sedang Tayang',
      'top' => 'Top 10 Anime',
      _ => 'Sedang Tren',
    };
    final section = MirainimeParser.section(await _home(), heading);
    return _paged(MirainimeParser.rowCards(section), false);
  }

  Future<List<Json>> _trending() async {
    try {
      final body = await _api.fetch('/search/popular', json: true);
      final data = jsonDecode(body);
      final list = data is List
          ? data
          : data is Map
              ? (data['trending'] ?? data['data'])
              : null;
      if (list is! List) return const <Json>[];
      return <Json>[
        for (final entry in list.whereType<Map>())
          if (entry['url'] != null)
            <String, dynamic>{
              'id': MirainimeParser.slugOf('${entry['url']}'),
              'title': entry['title'],
              'poster': entry['poster'] == null
                  ? null
                  : MirainimeApi.absolute('${entry['poster']}'),
              'rating': entry['rating']?.toString(),
              'status': '-',
            },
      ];
    } on DioException {
      return const <Json>[];
    } on FormatException {
      return const <Json>[];
    }
  }

  /// Situs hanya menampilkan episode terbaru di beranda (satu halaman).
  Future<Json> _latest(int page) async {
    if (page > 1) return _paged(const <Json>[], false);
    final cards = MirainimeParser.episodeCards(
      MirainimeParser.section(await _home(), 'Episode Terbaru'),
    );
    final seen = <Object?>{};
    return _paged(cards.where((c) => seen.add(c['id'])).toList(), false);
  }

  /// Hari ini (WIB) diambil dari beranda; hari lain dari halaman jadwal.
  Future<Json> _schedule(String day) async {
    const days = <String>[
      'senin', 'selasa', 'rabu', 'kamis', 'jumat', 'sabtu', 'minggu',
    ];
    final weekday = days.indexOf(day) + 1;
    final today = DateTime.now().toUtc().add(const Duration(hours: 7)).weekday;
    var items = weekday == today
        ? MirainimeParser.todaySchedule(await _home())
        : const <Json>[];
    if (items.isEmpty) {
      items = MirainimeParser.schedule(
        await _api.page('/jadwal-tayang-anime'),
        weekday,
      );
    }
    return <String, dynamic>{
      'data': <String, dynamic>{'items': items},
    };
  }

  Future<Json> _listing(String route, int page, {String term = ''}) async {
    final params = <String, String>{
      if (term.isNotEmpty) 'q': term,
      if (page > 1) 'page': '$page',
    };
    final uri = Uri(
      path: '/$route',
      queryParameters: params.isEmpty ? null : params,
    );
    final html = await _api.page(uri.toString());
    var cards = MirainimeParser.searchCards(html);
    if (cards.isEmpty && route.startsWith('genre/')) {
      cards = MirainimeParser.seasonalCards(html);
    }
    final hasNext = RegExp('[?&](?:amp;)?page=${page + 1}\\b').hasMatch(html);
    return _paged(cards, hasNext && cards.isNotEmpty);
  }

  // ----------------------------------------------------------------- detail

  Future<Json> _detail(RequestOptions options, String id) async {
    final slug = MirainimeParser.slugOf(id);
    if (slug.isEmpty) throw _notFound(options, 'Slug anime kosong.');
    final detail =
        MirainimeParser.detail(await _api.page('/anime/$slug'), slug);
    if (detail['title'] == null && (detail['episodes'] as List).isEmpty) {
      throw _notFound(options, 'Detail anime tidak terbaca: $slug');
    }
    return detail;
  }

  /// Situs tidak punya endpoint rekomendasi: ambil dari genre pertama.
  Future<Json> _similar(RequestOptions options, String id, int limit) async {
    final detail = await _detail(options, id);
    final genres = detail['genres'] as List<String>;
    if (genres.isEmpty) return _paged(const <Json>[], false);
    final slug = genres.first.toLowerCase().replaceAll(' ', '-');
    final listing = await _listing('genre/$slug', 1);
    return <String, dynamic>{
      'data': (listing['data'] as List<Json>)
          .where((item) => item['id'] != detail['id'])
          .take(limit)
          .toList(),
    };
  }

  // ----------------------------------------------------------------- stream

  Future<Json> _episode(RequestOptions options, String episodeId) async {
    final match = RegExp(r'^(.+)-ep-(\d+)$').firstMatch(episodeId);
    if (match == null) {
      throw _notFound(options, 'ID episode tidak dikenal: $episodeId');
    }
    final slug = match[1]!;
    final number = match[2]!;
    final episodePath = '/anime/$slug/episode/$number';

    final html = await _api.fetch(episodePath);
    final player =
        MirainimeParser.balancedJson(html, 'window.b2PlayerOptions');
    final tokens = player?['streamTokens'];
    final sigs = tokens is Map ? tokens['sigs'] : null;
    final signature = sigs is Map ? sigs[number] : null;
    final expiry = tokens is Map ? tokens['exp'] : null;
    if (signature == null || expiry == null) {
      throw _notFound(
        options,
        player == null
            ? 'Data player (b2PlayerOptions) tidak terbaca.'
            : 'Token stream episode $number tidak ditemukan.',
      );
    }

    final body = await _api.fetch(
      '$episodePath/streams',
      referer: episodePath,
      streamToken: '$expiry.$signature',
      json: true,
    );
    final streams = _decodeMap(options, body);

    final direct = <Json>[];
    for (final source in _maps(streams['gdriveSources'])) {
      _addSource(direct, 'Direct', source, isFile: true);
      final alternates = _maps(source['alternates']);
      for (var i = 0; i < alternates.length; i++) {
        _addSource(
          direct,
          'Direct cadangan ${i + 1}',
          <String, dynamic>{
            ...alternates[i],
            'resolution': source['resolution'],
          },
          isFile: true,
        );
      }
    }
    if (direct.isEmpty) {
      direct.addAll(await _downloadSources(slug, number));
    }
    // Resolusi tertinggi lebih dulu; mirror tetap urut di bawah utamanya.
    direct.sort((a, b) => _height(b).compareTo(_height(a)));

    final servers = <Json>[...direct];
    final hls = '${streams['hlsUrl'] ?? ''}';
    if (hls.isNotEmpty) {
      _addSource(servers, 'HLS', <String, dynamic>{
        'url': hls,
        'resolution': 'Auto',
      }, mime: 'application/vnd.apple.mpegurl');
    }
    for (final source in _maps(streams['sources'])) {
      _addSource(servers, 'Stream', source);
    }
    if (servers.isEmpty) {
      throw _notFound(options, 'Sumber stream belum tersedia.');
    }

    return <String, dynamic>{
      'data': <String, dynamic>{
        'episode_id': episodeId,
        'title': player?['title'],
        'headers': <String, String>{
          'User-Agent': MirainimeApi.userAgent,
          'Referer': MirainimeApi.baseUri.toString(),
        },
        'servers': servers,
      },
    };
  }

  /// Cadangan lewat `/download/url` kalau `/streams` tidak memberi file langsung.
  /// Kegagalan di sini tidak boleh menggagalkan pemutaran sumber lain.
  Future<List<Json>> _downloadSources(String slug, String number) async {
    final path = '/anime/$slug/download';
    final out = <Json>[];
    try {
      final html = await _api.fetch(path);
      final episode = MirainimeParser.downloadOverview(html)
          .where((e) => '${e['num']}' == number)
          .firstOrNull;
      final tokens =
          MirainimeParser.balancedJson(html, 'window.downloadTokens');
      final token = tokens?['${episode?['id']}'];
      if (episode == null || token == null) return out;

      for (final res in _maps(episode['resolutions'])) {
        final uri = Uri(
          path: '/download/url',
          queryParameters: <String, String>{
            'episode_id': '${episode['id']}',
            'resolution': '${res['res']}',
          },
        );
        final body = await _api.fetch(
          uri.toString(),
          referer: path,
          streamToken: '$token',
          json: true,
        );
        final link = jsonDecode(body);
        if (link is! Map) continue;
        _addSource(
          out,
          'Download',
          <String, dynamic>{
            'url': link['url'],
            'resolution': res['res'],
            'size': res['size'],
          },
          isFile: true,
        );
      }
    } on DioException {
      return out;
    } on FormatException {
      return out;
    }
    return out;
  }

  void _addSource(
    List<Json> out,
    String server,
    Json source, {
    bool isFile = false,
    String? mime,
  }) {
    final raw = '${source['url'] ?? ''}'.trim();
    if (raw.isEmpty) return;
    final url = MirainimeApi.absolute(raw);
    final isHls = url.toLowerCase().contains('.m3u8');
    final type = mime ??
        (isHls
            ? 'application/vnd.apple.mpegurl'
            : isFile
                ? 'video/mp4'
                : null);
    final bytes = num.tryParse('${source['size'] ?? ''}');
    out.add(<String, dynamic>{
      'server': server,
      'quality': '${source['resolution'] ?? 'Auto'}',
      'url': url,
      if (isFile) 'download_url': url,
      if (type != null) 'type': type,
      if (bytes != null) 'size_mb': bytes / (1024 * 1024),
    });
  }

  static int _height(Json source) =>
      int.tryParse(
        RegExp(r'\d+').firstMatch('${source['quality']}')?[0] ?? '',
      ) ??
      0;

  Json _decodeMap(RequestOptions options, String body) {
    try {
      final data = jsonDecode(body);
      if (data is Map) return Json.from(data);
    } on FormatException {
      // Ditangani di bawah.
    }
    throw _notFound(options, 'Respons stream bukan JSON yang valid.');
  }

  static List<Json> _maps(dynamic v) =>
      v is List ? v.whereType<Map>().map(Json.from).toList() : <Json>[];

  static Json _paged(List<Json> items, bool hasNext) => <String, dynamic>{
        'data': <Json>[
          for (final item in items)
            if ('${item['id']}'.isNotEmpty && item['title'] != null) item,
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
}
