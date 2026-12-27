import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as parser;

import '../config/app_config.dart';

typedef _Json = Map<String, dynamic>;

/// Port Dart dari scraper Hidoristream (by FruatreMaou).
/// Menerjemahkan kontrak `/anime/*` aplikasi ke halaman situs.
class HidoristreamAdapter {
  static const String userAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  final Dio _dio = Dio(BaseOptions(
    baseUrl: AppConfig.leviathanBaseUrl,
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 20),
    responseType: ResponseType.plain,
    headers: const {
      'User-Agent': userAgent,
      'Referer': '${AppConfig.leviathanBaseUrl}/',
    },
  ));

  Future<_Json> handle(RequestOptions o) async {
    final q = o.queryParameters;
    final page = int.tryParse('${q['page'] ?? 1}') ?? 1;
    final id = '${q['id'] ?? ''}';
    final term = '${q['q'] ?? ''}';
    switch (o.path) {
      case '/anime/hero':
        return _hero();
      case '/anime/popular':
        return _list({'order': 'popular'}, page);
      case '/anime/latest':
        return _list({'order': 'update'}, page);
      case '/anime/movies':
        return _list({'type': 'movie', 'order': 'update'}, page);
      case '/anime/upcoming':
        return _list({'status': 'upcoming'}, page);
      case '/anime/donghua':
        return {'data': <_Json>[], 'pagination': {'has_next': false}};
      case '/anime/schedule':
        return _schedule('${q['day'] ?? 'senin'}');
      case '/anime/search':
      case '/anime/suggest':
        final path = page > 1 ? '/page/$page/' : '/';
        return _cards(await _page(path, {'s': term}));
      case '/anime/detail':
        return _detail(id);
      case '/anime/similar':
        final doc = await _page('/anime/$id/');
        final limit = int.tryParse('${q['limit'] ?? 6}') ?? 6;
        return {
          'data': doc
              .querySelectorAll('.bixbox .listupd article')
              .take(limit)
              .map(_card)
              .toList(),
          'pagination': {'has_next': false},
        };
      case '/anime/episode':
        return _episode(o, id);
    }
    if (o.path.startsWith('/anime/genre/')) {
      final slug = o.path.substring('/anime/genre/'.length);
      final suffix = page > 1 ? 'page/$page/' : '';
      return _cards(await _page('/genres/$slug/$suffix'));
    }
    throw _error(o, 'Endpoint tidak didukung: ${o.path}');
  }

  Future<Document> _page(String path, [_Json? query]) async {
    final res = await _dio.get<String>(path, queryParameters: query);
    return parser.parse(res.data ?? '');
  }

  Future<_Json> _list(Map<String, String> filter, int page) async =>
      _cards(await _page('/anime/', {...filter, if (page > 1) 'page': page}));

  _Json _cards(Document doc) => {
        'data': doc.querySelectorAll('.listupd article').map(_card).toList(),
        'pagination': {
          'has_next':
              doc.querySelector('.hpage a.r, .pagination a.next') != null,
        },
      };

  _Json _card(Element e) {
    final a = e.querySelector('.bsx > a');
    final episode = _text(e, '.eggepisode, .bt .epx');
    return {
      'id': _slug(a?.attributes['href']),
      'title': a?.attributes['title'] ?? _text(e, '.tt'),
      'poster': _image(e),
      'type': _text(e, '.eggtype, .typez') ?? 'TV',
      'status': _text(e, '.status') ?? '-',
      'current_episode': episode,
    };
  }

  Future<_Json> _hero() async {
    final doc = await _page('/');
    return {
      'data': [
        for (final slide in doc.querySelectorAll('.slidtop .slide-item'))
          () {
            final a = slide.querySelector('.info-left .title a, .poster a');
            final poster = slide.querySelector('.poster');
            final image = poster == null ? null : _image(poster);
            return <String, dynamic>{
              'id': _slug(a?.attributes['href']),
              'title': a?.text.trim(),
              'poster': image,
              'banner': image,
              'synopsis': _text(slide, '.excerpt .story'),
            };
          }(),
      ],
    };
  }

  Future<_Json> _schedule(String day) async {
    const english = {
      'senin': 'monday', 'selasa': 'tuesday', 'rabu': 'wednesday',
      'kamis': 'thursday', 'jumat': 'friday', 'sabtu': 'saturday',
      'minggu': 'sunday',
    };
    final doc = await _page('/schedule/');
    final items = <_Json>[];
    for (final box in doc.querySelectorAll('.bixbox')) {
      final head = (_text(box, '.releases h3, h3') ?? '').toLowerCase();
      final key = day.toLowerCase();
      if (!head.contains(key) && !head.contains(english[key] ?? key)) continue;
      for (final b in box.querySelectorAll('.bsx')) {
        final a = b.querySelector('a');
        items.add({
          'id': _slug(a?.attributes['href']),
          'title': a?.attributes['title'] ?? _text(b, '.tt'),
          'poster': _image(b),
          'current_episode': _text(b, '.sb'),
          'air_time': _text(b, '.epx') ?? 'TBA',
        });
      }
    }
    return {'data': {'items': items}};
  }

  Future<_Json> _detail(String id) async {
    final doc = await _page('/anime/$id/');
    final root = doc.documentElement!;
    final info = <String, String>{};
    for (final span in root.querySelectorAll('.infox .spe span')) {
      final i = span.text.indexOf(':');
      if (i > 0) {
        info[span.text.substring(0, i).trim().toLowerCase()] =
            span.text.substring(i + 1).trim();
      }
    }
    // Situs mengurutkan episode terbaru di atas.
    final list = root.querySelectorAll('.eplister ul li').reversed.toList();
    final thumb = root.querySelector('.thumb');
    return {
      'data': {
        'id': id,
        'title': _text(root, 'h1.entry-title'),
        'synopsis': _text(root, '.synp .entry-content'),
        'poster': thumb == null ? null : _image(thumb),
        'rating': _text(root, '.rating strong')?.replaceAll('Rating', '').trim(),
        'type': info['type'] ?? info['tipe'] ?? 'TV',
        'status': info['status'] ?? '-',
        'duration': info['duration'] ?? info['durasi'],
        'season': info['season'],
        'genres': [
          for (final g in root.querySelectorAll('.genxed a')) g.text.trim(),
        ],
        'episodes': [
          for (var i = 0; i < list.length; i++)
            {
              'episode_number':
                  int.tryParse(_text(list[i], '.epl-num') ?? '') ?? i + 1,
              'episode_id':
                  _slug(list[i].querySelector('a')?.attributes['href']),
              'title': _text(list[i], '.epl-title'),
              'released_at': _text(list[i], '.epl-date'),
            },
        ],
        'relations': <_Json>[],
      },
    };
  }

  Future<_Json> _episode(RequestOptions o, String id) async {
    // Player dan unduhan bisa membentuk ID `<slug>-ep-<n>`.
    final built = RegExp(r'^(.+)-ep-(\d+)$').firstMatch(id);
    if (built != null) {
      final detail = await _detail(built[1]!);
      for (final e in (detail['data'] as Map)['episodes'] as List) {
        if ('${e['episode_number']}' == built[2]) id = '${e['episode_id']}';
      }
    }
    final doc = await _page('/$id/');
    final servers = <_Json>[];
    final seen = <String>{};
    void add(String name, String? raw, {required bool direct}) {
      if (raw == null || raw.isEmpty || raw.startsWith('about:')) return;
      final url = raw.startsWith('//') ? 'https:$raw' : raw;
      if (!seen.add(url)) return;
      servers.add({
        'server': name,
        'url': url,
        if (direct) 'download_url': url,
        'type': !direct
            ? 'text/html'
            : url.contains('.m3u8')
                ? 'application/vnd.apple.mpegurl'
                : 'video/mp4',
      });
    }

    for (final option in doc.querySelectorAll('select.mirror option')) {
      final value = option.attributes['value'] ?? '';
      if (value.isEmpty) continue;
      String html;
      try {
        html = utf8.decode(base64.decode(base64.normalize(value)));
      } on FormatException {
        continue;
      }
      final mirror = parser.parse(html);
      final video = mirror.querySelector('video source[src], video[src]');
      final frame = mirror.querySelector('iframe');
      add(
        option.text.trim(),
        video?.attributes['src'] ??
            frame?.attributes['data-src'] ??
            frame?.attributes['src'],
        direct: video != null,
      );
    }
    final main = doc.querySelector('#embed_holder iframe, .player-embed iframe');
    add('Default',
        main?.attributes['data-src'] ?? main?.attributes['src'],
        direct: false);
    // Video langsung dicoba lebih dulu, embed jadi cadangan.
    servers.sort((a, b) =>
        (a['type'] == 'text/html' ? 1 : 0) - (b['type'] == 'text/html' ? 1 : 0));
    if (servers.isEmpty) {
      throw _error(o, 'Sumber stream belum tersedia.');
    }
    return {
      'data': {
        'episode_id': id,
        'headers': {
          'User-Agent': userAgent,
          'Referer': '${AppConfig.leviathanBaseUrl}/',
        },
        'servers': servers,
        'subtitles': <_Json>[],
      },
    };
  }

  static String? _text(Element e, String selector) {
    final s = e.querySelector(selector)?.text.trim();
    return s == null || s.isEmpty ? null : s;
  }

  static String? _image(Element e) {
    for (final img in e.querySelectorAll('img')) {
      for (final key in ['data-src', 'data-lazy-src', 'src']) {
        final v = img.attributes[key];
        if (v != null && !v.startsWith('data:')) return v;
      }
    }
    return null;
  }

  static String _slug(String? url) => Uri.parse(url ?? '')
      .pathSegments
      .lastWhere((s) => s.isNotEmpty, orElse: () => '');

  static DioException _error(RequestOptions o, String message) => DioException(
        requestOptions: o,
        response: Response(requestOptions: o, statusCode: 404),
        type: DioExceptionType.badResponse,
        message: message,
      );
}
