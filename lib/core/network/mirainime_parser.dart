// Port parser mirainime.js by JH a.k.a Dhika — FIONY BOT. Jangan hapus kredit.
// Penambahan dibanding script asli: ekstraksi poster.
import 'dart:convert';

import 'mirainime_api.dart';

typedef Json = Map<String, dynamic>;

/// Fungsi parsing murni (HTML -> map sesuai kontrak `/anime/*`).
abstract final class MirainimeParser {
  static const String _type = r'(TV|ONA|OVA|Movie|Special)';

  static String decode(String raw) => raw
      .replaceAllMapped(
        RegExp(r'&#x([0-9a-fA-F]+);'),
        (m) => _char(int.tryParse(m[1]!, radix: 16), m[0]!),
      )
      .replaceAllMapped(
        RegExp(r'&#(\d+);'),
        (m) => _char(int.tryParse(m[1]!), m[0]!),
      )
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');

  static String _char(int? code, String fallback) =>
      code == null || code > 0x10FFFF ? fallback : String.fromCharCode(code);

  static String stripTags(String raw) => decode(
        raw
            .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
            .replaceAll(RegExp(r'<[^>]+>'), ' '),
      ).replaceAll(RegExp(r'\s+'), ' ').trim();

  static String slugOf(String input) {
    var s = input.trim();
    if (s.startsWith('http')) s = Uri.tryParse(s)?.path ?? s;
    s = s.replaceAll(RegExp(r'^/+|/+$'), '');
    if (s.startsWith('anime/')) s = s.substring(6);
    return s.split('/').first;
  }

  static String? _group(String pattern, String source) {
    final match = RegExp(pattern).firstMatch(source);
    if (match == null) return null;
    for (var i = 1; i <= match.groupCount; i++) {
      final value = match.group(i);
      if (value != null) {
        final text = decode(value).trim();
        return text.isEmpty ? null : text;
      }
    }
    return null;
  }

  static String? _poster(String block) {
    final src = _group(r'<img[^>]*?\s(?:data-src|src)="([^"]+)"', block);
    if (src == null || src.startsWith('data:')) return null;
    return MirainimeApi.absolute(src);
  }

  static String? _cardTitle(String block) =>
      _group(r'<h3[^>]*>([^<]*)</h3>|<p[^>]*font-medium[^>]*>([^<]*)</p>', block);

  static List<Json> searchCards(String html) {
    const start =
        r'<div class="flex gap-3 sm:gap-4 py-4[^"]*"\s*data-ctx-type="anime"';
    return <Json>[
      for (final m in RegExp('$start[\\s\\S]*?(?=$start|</main>|\$)')
          .allMatches(html))
        if (_group(r'<a href="([^"]+)"', m[0]!) case final String href)
          _searchCard(m[0]!, href),
    ];
  }

  static Json _searchCard(String block, String href) {
    final title = RegExp(r'<h3[^>]*>\s*<a[^>]*>([\s\S]*?)</a>').firstMatch(block);
    final meta = RegExp(
      r'<div class="flex flex-wrap items-center gap-x-2[^>]*>([\s\S]*?)</div>',
    ).firstMatch(block);
    final parts = <String>[
      for (final span
          in RegExp(r'<span[^>]*>([^<]*)</span>').allMatches(meta?[1] ?? ''))
        decode(span[1]!).trim(),
    ];
    String? part(String pattern) => parts
        .where((p) => RegExp(pattern, caseSensitive: false).hasMatch(p))
        .firstOrNull;
    return <String, dynamic>{
      'id': slugOf(href),
      'title': title == null ? null : stripTags(title[1]!),
      'poster': _poster(block),
      'rating': _group(
        r'<svg[^>]*viewBox="0 0 20 20"[^>]*>[\s\S]*?</svg>\s*([\d.]+)\s*</div>',
        block,
      ),
      'views': int.tryParse(
        _group(r'([\d,]+)\s*views', block)?.replaceAll(',', '') ?? '',
      ),
      'type': part('^$_type\$') ?? 'TV',
      'status': part('ongoing|complete') ?? '-',
    };
  }

  static List<Json> episodeCards(String html) {
    const href = r'(?:https://[^"]*?)?/anime/[^"/]+/episode/\d+';
    final re = RegExp(
      '<a href="($href)"[\\s\\S]*?</a>\\s*'
      '(?=<a href="$href"|</div>\\s*</div>\\s*</section>|\$)',
    );
    return <Json>[
      for (final m in re.allMatches(html))
        <String, dynamic>{
          'id': slugOf(m[1]!),
          'title': _cardTitle(m[0]!),
          'poster': _poster(m[0]!),
          'current_episode': int.tryParse(
            _group(r'/episode/(\d+)', m[1]!) ?? '',
          ),
          'type': _group('<span[^>]*>$_type</span>', m[0]!) ?? 'TV',
          'rating': _group(r'(?:★|⭐)\s*([\d.]+)', m[0]!),
          'uploaded_ago':
              _group(r'(\d+\s*(?:detik|menit|jam|hari)\s*yang lalu)', m[0]!),
          'status': '-',
        },
    ];
  }

  static List<Json> seasonalCards(String html) {
    const href = r'(?:https://[^"]*?)?/anime/[^"/]+';
    final re = RegExp(
      '<a href="($href)"[^>]*class="group[\\s\\S]*?'
      '(?=<a href="$href"[^>]*class="group|</section>|\$)',
    );
    return <Json>[
      for (final m in re.allMatches(html))
        <String, dynamic>{
          'id': slugOf(m[1]!),
          'title': _cardTitle(m[0]!),
          'poster': _poster(m[0]!),
          'rating': _group(r'(?:★|⭐)\s*([\d.]+)', m[0]!),
          'type': _group('>\\s*$_type\\s*<', m[0]!) ?? 'TV',
          'status': '-',
          'genres': <String>[
            for (final g in RegExp(
              r'<span[^>]*rounded-full[^>]*>\s*([A-Za-z][A-Za-z\s]*)\s*</span>',
            ).allMatches(m[0]!))
              if (!RegExp('^$_type\$').hasMatch(g[1]!.trim())) g[1]!.trim(),
          ],
        },
    ];
  }

  /// Isi `<section>` beranda yang berjudul [title]; kosong kalau tidak ada.
  /// Dicari lewat `<h2>` karena teks judul juga muncul di meta dan sidebar.
  static String section(String html, String title) {
    final heading =
        RegExp('<h2[^>]*>\\s*${RegExp.escape(title)}\\s*</h2>').firstMatch(html);
    if (heading == null) return '';
    final end = html.indexOf('</section>', heading.end);
    return html.substring(heading.end, end < 0 ? html.length : end);
  }

  /// Kartu poster pada baris geser beranda (Sedang Tren, Top 10 Anime, dll).
  static List<Json> rowCards(String html) {
    final re = RegExp(
      r'<a href="((?:https://[^"]*?)?/anime/[^"/]+)"[^>]*>[\s\S]*?</a>',
    );
    return <Json>[
      for (final m in re.allMatches(html))
        <String, dynamic>{
          'id': slugOf(m[1]!),
          'title': _group(r'<img[^>]*?\salt="([^"]*)"', m[0]!),
          'poster': _poster(m[0]!),
          'rating': _group(r'★\s*([\d.]+)', m[0]!),
          'status': '-',
        },
    ];
  }

  /// Baris "Tayang Hari Ini": jam di badge kiri, nomor episode di kanan.
  static List<Json> todaySchedule(String html) {
    final re = RegExp(
      r'<a href="((?:https://[^"]*?)?/anime/[^"/]+)"[^>]*>[\s\S]*?</a>',
    );
    return <Json>[
      for (final m in re.allMatches(section(html, 'Tayang Hari Ini')))
        if (_group(r'<img[^>]*?\salt="([^"]*)"', m[0]!)
            case final String title)
          <String, dynamic>{
            'id': slugOf(m[1]!),
            'title': title,
            'poster': _poster(m[0]!),
            'air_time':
                _group(r'>\s*(\d{1,2}:\d{2})\s*</span>', m[0]!) ?? 'TBA',
            'episode': int.tryParse(_group(r'>\s*EP\s*(\d+)', m[0]!) ?? ''),
          },
    ];
  }

  /// Jadwal satu hari; [weekday] memakai konvensi `DateTime.weekday`.
  static List<Json> schedule(String html, int weekday) {
    final tabs = RegExp(r'''<button @click="tab = '(\d{4}-\d{2}-\d{2})'"''');
    final date = tabs
        .allMatches(html)
        .map((m) => m[1]!)
        .where((d) => DateTime.tryParse(d)?.weekday == weekday)
        .firstOrNull;
    if (date == null) return const <Json>[];
    final block = RegExp(
      "x-show=\"tab === '$date'\"[\\s\\S]*?"
      "(?=x-show=\"tab === '\\d{4}-\\d{2}-\\d{2}'\"|</section>|\$)",
    ).firstMatch(html)?[0];
    if (block == null) return const <Json>[];
    const href = r'(?:https://[^"]*?)?/anime/[^"/]+';
    return <Json>[
      for (final m in RegExp('<a href="($href)"[\\s\\S]*?(?=<a href="$href"|\$)')
          .allMatches(block))
        if (_cardTitle(m[0]!) case final String title)
          <String, dynamic>{
            'id': slugOf(m[1]!),
            'title': title,
            'poster': _poster(m[0]!),
            'air_time': _group(r'<span>(\d{1,2}:\d{2})</span>', m[0]!) ?? 'TBA',
            'episode': int.tryParse(_group(r'EP\s*(\d+)', m[0]!) ?? ''),
          },
    ];
  }

  static Json? _jsonLd(String html, bool Function(Map<dynamic, dynamic>) test) {
    final re =
        RegExp(r'<script type="application/ld\+json">([\s\S]*?)</script>');
    for (final m in re.allMatches(html)) {
      final dynamic data;
      try {
        data = jsonDecode(m[1]!);
      } on FormatException {
        continue;
      }
      final nodes = data is Map && data['@graph'] is List
          ? data['@graph'] as List
          : <dynamic>[data];
      for (final node in nodes) {
        if (node is Map && test(node)) return Json.from(node);
      }
    }
    return null;
  }

  static Json detail(String html, String slug) {
    final info = <String, String>{
      for (final m in RegExp(
        r'<span class="text-gray-500 text-xs">([^<]+)</span>\s*'
        r'<p class="text-gray-200 font-medium">([^<]*)</p>',
      ).allMatches(html))
        m[1]!.trim().toLowerCase(): decode(m[2]!).trim(),
    };
    final genreBlock = RegExp(
      r'itemprop="genre">([\s\S]*?)</div>\s*<div class="flex flex-wrap gap-3',
    ).firstMatch(html)?[1];
    final synopsis = RegExp(
      r'<h2[^>]*>Synopsis</h2>\s*<div[^>]*itemprop="description"[^>]*>'
      r'([\s\S]*?)</div>',
    ).firstMatch(html)?[1];
    final series = _jsonLd(html, (n) {
      final t = n['@type'];
      return t == 'TVSeries' || (t is List && t.contains('TVSeries'));
    });
    final list = _jsonLd(
      html,
      (n) =>
          n['@type'] == 'ItemList' &&
          '${n['name']}'.toLowerCase().contains('episode'),
    );

    final episodes = <Json>[];
    for (final raw in (list?['itemListElement'] as List?) ?? const <dynamic>[]) {
      if (raw is! Map) continue;
      final item = raw['item'] is Map ? raw['item'] as Map : const {};
      final number =
          int.tryParse('${item['episodeNumber'] ?? raw['position'] ?? ''}');
      if (number == null) continue;
      episodes.add(<String, dynamic>{
        'episode_number': number,
        'episode_id': '$slug-ep-$number',
        'title': item['name'],
      });
    }
    episodes.sort(
      (a, b) =>
          (a['episode_number'] as int).compareTo(b['episode_number'] as int),
    );

    final image = series?['image'];
    final poster = image is String
        ? image
        : _group(r'<meta property="og:image" content="([^"]+)"', html);

    return <String, dynamic>{
      'id': slug,
      'title': _group(
        r'<h2 class="text-xl md:text-2xl font-bold text-white[^"]*">([^<]*)</h2>',
        html,
      ),
      'alt_titles': <String>[
        for (final alt in <String?>[
          _group(r'</h2>\s*<p class="text-sm text-purple-300[^"]*">([^<]*)</p>', html),
          _group(r'<p class="text-xs text-gray-400">([^<]*)</p>', html),
        ])
          if (alt != null) alt,
      ],
      'synopsis': synopsis == null ? null : stripTags(synopsis),
      'poster': poster == null ? null : MirainimeApi.absolute(poster),
      'status': _group(
        r'<span class="px-3 py-1 text-xs font-medium rounded-full\s*'
        r'bg-(?:blue|green|yellow|gray)-\d+/\d+ text-\w+-\d+\s*">([^<]*)</span>',
        html,
      ),
      'type': _group(
        r'<span class="px-3 py-1 text-xs font-medium rounded-full bg-white/20 text-white">([^<]*)</span>',
        html,
      ),
      'rating': _group(
        r'<span class="px-3 py-1 text-xs font-medium rounded-full bg-purple-600/80 text-purple-100">⭐\s*([\d.]+)</span>',
        html,
      ),
      'studio': info['studio'],
      'season': info['season'],
      'duration': info['duration'],
      'genres': <String>[
        for (final g in RegExp(
          r'<a href="[^"]*/genre/[a-z0-9-]+"[^>]*>\s*([^<]+?)\s*</a>',
        ).allMatches(genreBlock ?? ''))
          decode(g[1]!).trim(),
      ],
      'episodes': episodes,
      'relations': const <Json>[],
    };
  }

  /// Objek JSON yang di-assign ke [variable] di dalam `<script>`.
  static Json? balancedJson(String html, String variable) {
    final match =
        RegExp('${RegExp.escape(variable)}\\s*=\\s*\\{').firstMatch(html);
    if (match == null) return null;
    final start = match.end - 1;
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < html.length; i++) {
      final c = html[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == r'\') {
          escaped = true;
        } else if (c == '"') {
          inString = false;
        }
      } else if (c == '"') {
        inString = true;
      } else if (c == '{') {
        depth++;
      } else if (c == '}' && --depth == 0) {
        try {
          final data = jsonDecode(html.substring(start, i + 1));
          return data is Map ? Json.from(data) : null;
        } on FormatException {
          return null;
        }
      }
    }
    return null;
  }

  /// Daftar episode di halaman download: id internal + resolusi/ukuran.
  static List<Json> downloadOverview(String html) {
    final raw = RegExp(r'''x-init="init\(JSON\.parse\('(\[.*?\])'\)\)"''')
        .firstMatch(html)?[1];
    if (raw == null) return const <Json>[];
    try {
      final data = jsonDecode(
        raw
            .replaceAll(r'\u0022', '"')
            .replaceAll(r"\'", "'")
            .replaceAll(r'\\', r'\'),
      );
      return data is List
          ? data.whereType<Map>().map(Json.from).toList()
          : const <Json>[];
    } on FormatException {
      return const <Json>[];
    }
  }
}
