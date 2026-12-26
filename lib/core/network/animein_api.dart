import 'package:dio/dio.dart';

import '../config/app_config.dart';

class AnimeinError implements Exception {
  const AnimeinError({
    required this.code,
    required this.message,
    this.status,
    this.data,
  });

  final String code;
  final String message;
  final int? status;
  final dynamic data;

  @override
  String toString() => 'AnimeinError($code, $status): $message';
}

/// Dart client for the documented Animein API.
/// Dio uses the platform TLS/ALPN implementation. It intentionally does not
/// impersonate a browser TLS fingerprint or bypass Cloudflare challenges.
class AnimeinApi {
  AnimeinApi._();
  static final AnimeinApi instance = AnimeinApi._();

  final Dio _dio = Dio(BaseOptions(
    baseUrl: AppConfig.animeinBaseUrl,
    connectTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(seconds: 20),
    sendTimeout: const Duration(seconds: 20),
    headers: const {
      'Accept': 'application/json',
      'Accept-Language': 'en-US,en;q=0.9',
      'X-Requested-With': 'okeko.animein.stream',
      'User-Agent': 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
    },
    responseType: ResponseType.json,
    validateStatus: (_) => true,
  ));

  String? _guestToken;
  DateTime _guestRefreshAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<String>? _guestPending;
  String? _accessToken;
  String? _refreshToken;
  Future<void>? _loginPending;
  Future<void>? _refreshPending;

  AnimeinError _error(dynamic payload, int? status, [String fallback = 'Permintaan Animein gagal']) {
    final map = payload is Map ? payload : const <String, dynamic>{};
    return AnimeinError(
      code: '${map['code'] ?? map['error_code'] ?? 'API_ERROR'}',
      message: '${map['message'] ?? map['error_message'] ?? map['msg'] ?? fallback}',
      status: status,
      data: payload,
    );
  }

  Map<String, dynamic> _map(dynamic value) => value is Map
      ? Map<String, dynamic>.from(value)
      : <String, dynamic>{};

  Future<String> ensureGuest({bool force = false}) async {
    if (!force && _guestToken != null && DateTime.now().isBefore(_guestRefreshAt)) {
      return _guestToken!;
    }
    final pending = _guestPending;
    if (pending != null) return pending;
    final future = () async {
      final response = await _dio.post<dynamic>('/auth/guest', data: {
        'app_id': AppConfig.animeinAppId,
        'package_name': AppConfig.animeinPackageName,
        'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      });
      final root = _map(response.data);
      if (response.statusCode == null || response.statusCode! >= 400 || root['error'] == true) {
        throw _error(root, response.statusCode, 'Gagal mengambil token tamu Animein');
      }
      final tokens = _map(_map(root['data'])['tokens']);
      final token = tokens['guest_token']?.toString();
      if (token == null || token.isEmpty) {
        throw _error(root, response.statusCode, 'Respons token tamu tidak valid');
      }
      final now = DateTime.now();
      final expires = int.tryParse('${tokens['expires_in']}') ?? 600;
      final refreshAfter = int.tryParse('${tokens['refresh_after']}') ?? (expires - 60);
      _guestToken = token;
      _guestRefreshAt = now.add(Duration(seconds: refreshAfter.clamp(1, expires).toInt()));
      return token;
    }();
    _guestPending = future;
    try {
      return await future;
    } finally {
      _guestPending = null;
    }
  }

  Future<void> login() async {
    if (_accessToken != null && _accessToken!.isNotEmpty) return;
    if (!AppConfig.hasAnimeinCredentials) {
      throw const AnimeinError(
        code: 'ANIMEIN_CREDENTIALS_MISSING',
        message: 'Tambahkan ANIMEIN_USERNAME atau ANIMEIN_EMAIL dan ANIMEIN_PASSWORD di GitHub Actions Secrets.',
      );
    }
    final pending = _loginPending;
    if (pending != null) return pending;
    final future = () async {
      final identity = AppConfig.animeinEmail.isNotEmpty
          ? AppConfig.animeinEmail
          : AppConfig.animeinUsername;
      _storeTokens(await request('POST', '/auth/login', form: {
        'username_or_email': identity,
        'password': AppConfig.animeinPassword,
        'device_name': 'leviathan-flutter',
      }));
    }();
    _loginPending = future;
    try {
      await future;
    } finally {
      _loginPending = null;
    }
  }

  void _storeTokens(dynamic payload) {
    final data = _map(payload);
    final nested = _map(data['tokens']);
    final tokens = nested.isNotEmpty ? nested : data;
    final access = tokens['access_token']?.toString();
    if (access == null || access.isEmpty) {
      throw const AnimeinError(
        code: 'INVALID_TOKEN_RESPONSE',
        message: 'Respons access token tidak valid',
      );
    }
    _accessToken = access;
    _refreshToken = tokens['refresh_token']?.toString() ?? _refreshToken;
  }

  /// Renews the access token once for all concurrent callers. Falls back to a
  /// fresh login when the refresh token is missing or rejected.
  Future<void> _refresh() async {
    final pending = _refreshPending;
    if (pending != null) return pending;
    final future = () async {
      final token = _refreshToken;
      _accessToken = null;
      _refreshToken = null;
      if (token != null && token.isNotEmpty) {
        try {
          _storeTokens(await request('POST', '/auth/refresh',
              jsonBody: {'refresh_token': token}));
          _refreshToken ??= token;
          return;
        } on AnimeinError catch (error) {
          if (error.status != 400 && error.status != 401) {
            _refreshToken = token;
            rethrow;
          }
        }
      }
      await login();
    }();
    _refreshPending = future;
    try {
      await future;
    } finally {
      _refreshPending = null;
    }
  }

  Future<dynamic> request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    dynamic jsonBody,
    Map<String, dynamic>? form,
    bool access = false,
  }) async {
    if (access && _accessToken == null) await (_refreshPending ?? login());
    final headers = <String, dynamic>{};
    headers['X-Guest-Token'] = await ensureGuest();
    if (access) headers['Authorization'] = 'Bearer $_accessToken';

    Future<Response<dynamic>> send() => _dio.request<dynamic>(
      path,
      queryParameters: query,
      data: jsonBody ?? form,
      options: Options(
        method: method,
        headers: headers,
        contentType: form != null
            ? Headers.formUrlEncodedContentType
            : jsonBody != null
                ? Headers.jsonContentType
                : null,
      ),
    );

    var response = await send();
    var root = _map(response.data);
    final code = '${root['code'] ?? ''}';
    if (response.statusCode == 401 &&
        (code == 'GUEST_TOKEN_REQUIRED' || code == 'INVALID_GUEST_TOKEN')) {
      headers['X-Guest-Token'] = await ensureGuest(force: true);
      response = await send();
      root = _map(response.data);
    } else if (response.statusCode == 401 && access &&
        (code == 'AUTH_REQUIRED' || code == 'INVALID_ACCESS_TOKEN')) {
      // Skip the refresh if another request already renewed the token.
      if (_refreshPending != null || headers['Authorization'] == 'Bearer $_accessToken') {
        await _refresh();
      }
      if (_accessToken == null) await login();
      headers['Authorization'] = 'Bearer $_accessToken';
      response = await send();
      root = _map(response.data);
    }
    if (response.statusCode == null || response.statusCode! >= 400 || root['error'] == true) {
      throw _error(response.data, response.statusCode);
    }
    return root['data'];
  }

  Future<Map<String, dynamic>> home({int limit = 10, String day = 'RANDOM'}) async =>
      _map(await request('GET', '/data/home/list', query: {'limit': limit, 'day': day}));

  Future<List<dynamic>> movies({String keyword = '', int page = 1, String sort = ''}) =>
      _list('/3/2/explore/movie', {'keyword': keyword, 'page': page, 'sort': sort});

  Future<List<dynamic>> byGenre(String id, {int page = 1}) =>
      _list('/3/2/explore/movie_genre', {'id_genre': id, 'page': page, 'sort': ''});

  /// [type] is one of SERIES, ONA, SPECIAL, OVA, MOVIE.
  Future<List<dynamic>> byType(String type, {int page = 1}) =>
      _list('/3/2/explore/movie_type', {'type': type, 'page': page, 'sort': ''});

  Future<List<dynamic>> popular({int limit = 27}) =>
      _list('/3/2/home/popular', {'limit': limit, 'genre_in': ''});

  Future<List<dynamic>> latestEpisodes({int page = 1, int limit = 10}) =>
      _list('/data/home/list_new_episode', {'page': page, 'limit': limit});

  Future<List<dynamic>> schedule(String day, {int page = 1}) =>
      _list('/3/2/schedule/data', {'day': day.toUpperCase(), 'page': page});

  Future<List<dynamic>> genres() => _list('/3/2/explore/genre', null, 'genre');

  Future<Map<String, dynamic>?> movie(String id) async {
    final data = _map(await request('GET', '/3/2/movie/detail/${Uri.encodeComponent(id)}'));
    return data['movie'] is Map ? Map<String, dynamic>.from(data['movie']) : null;
  }

  Future<List<dynamic>> episodes(String id, {int page = 1}) => _list(
        '/3/2/movie/episode/${Uri.encodeComponent(id)}',
        {'page': page, 'search': ''},
        'episode',
      );

  /// Walks every episode page. After page 1, pages are fetched in small batches
  /// until one is empty, repeats, or is shorter than the first page.
  Future<List<Map<String, dynamic>>> allEpisodes(String id) async {
    const batch = 4;
    const maxPage = 100;
    final byId = <String, Map<String, dynamic>>{};
    bool add(List<dynamic> rows) {
      final before = byId.length;
      for (final row in rows.whereType<Map>()) {
        byId['${row['id']}'] = Map<String, dynamic>.from(row);
      }
      return byId.length > before;
    }

    final first = await episodes(id);
    if (!add(first)) return byId.values.toList();
    for (var page = 2; page <= maxPage; page += batch) {
      final results = await Future.wait(
        [for (var p = page; p < page + batch; p++) episodes(id, page: p)],
      );
      for (final rows in results) {
        if (!add(rows) || rows.length < first.length) return byId.values.toList();
      }
    }
    return byId.values.toList();
  }

  Future<Map<String, dynamic>> stream(String episodeId) async => _map(await request(
      'GET', '/3/2/episode/streamnew/${Uri.encodeComponent(episodeId)}', access: true));

  Future<List<dynamic>> _list(String path, Map<String, dynamic>? query, [String key = 'movie']) async {
    final data = _map(await request('GET', path, query: query));
    return data[key] is List ? data[key] as List : <dynamic>[];
  }
}
