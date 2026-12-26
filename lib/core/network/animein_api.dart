import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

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

  late final Dio _dio = _createDio();

  Dio _createDio() {
    final dio = Dio(BaseOptions(
      baseUrl: AppConfig.animeinBaseUrl,
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 20),
      responseType: ResponseType.plain,
      contentType: Headers.jsonContentType,
      headers: const {
        'Accept': 'application/json',
        'Accept-Language': 'en-US,en;q=0.9',
        'Cache-Control': 'no-cache',
        'X-Requested-With': 'okeko.animein.stream',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
      },
      // Keep non-2xx responses available for structured API/Cloudflare errors.
      validateStatus: (_) => true,
    ));

    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 20)
          ..idleTimeout = const Duration(seconds: 15)
          ..maxConnectionsPerHost = 6
          ..autoUncompress = true;
        // Retain normal platform certificate validation. Dart's HttpClient
        // negotiates ALPN where supported; it does not expose Node's complete
        // TLS cipher/sigalgs/ecdhCurve controls.
        return client;
      },
    );

    return dio;
  }

  dynamic _decodeResponse(dynamic body, int? status) {
    if (body == null) return null;
    if (body is Map || body is List) return body;
    final text = body.toString().trim();
    if (text.isEmpty) return null;
    try {
      return jsonDecode(text);
    } on FormatException {
      final lower = text.toLowerCase();
      if (lower.contains('just a moment') ||
          lower.contains('/cdn-cgi/challenge-platform/') ||
          lower.contains('cf_chl_opt') ||
          lower.contains('enable javascript and cookies')) {
        throw AnimeinError(
          code: 'CLOUDFLARE_CHALLENGE',
          message: 'Cloudflare meminta verifikasi sebelum API Animein dapat diakses.',
          status: status,
          data: text.length > 1200 ? text.substring(0, 1200) : text,
        );
      }
      throw AnimeinError(
        code: 'NON_JSON_RESPONSE',
        message: 'Animein mengembalikan respons non-JSON (HTTP ${status ?? 0}).',
        status: status,
        data: text.length > 1200 ? text.substring(0, 1200) : text,
      );
    }
  }

  dynamic _responseData(Response<dynamic> response) =>
      _decodeResponse(response.data, response.statusCode);


  String? _guestToken;
  DateTime _guestRefreshAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<String>? _guestPending;
  String? _accessToken;
  String? _refreshToken;
  Future<void>? _loginPending;
  Future<void>? _refreshPending;

  AnimeinError _error(dynamic payload, int? status, [String fallback = 'Permintaan Animein gagal']) {
    final map = payload is Map ? payload : const <String, dynamic>{};
    final raw = payload is String ? payload.toLowerCase() : '';
    final isChallenge = raw.contains('just a moment') ||
        raw.contains('/cdn-cgi/challenge-platform/') ||
        raw.contains('cf_chl_opt');
    return AnimeinError(
      code: isChallenge
          ? 'CLOUDFLARE_CHALLENGE'
          : '${map['code'] ?? map['error_code'] ?? (payload is Map ? 'API_ERROR' : 'NON_JSON_RESPONSE')}',
      message: isChallenge
          ? 'Cloudflare meminta verifikasi sebelum API Animein dapat diakses.'
          : '${map['message'] ?? map['error_message'] ?? map['msg'] ?? fallback}',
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
      final root = _map(_responseData(response));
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
    var root = _map(_responseData(response));
    final code = '${root['code'] ?? ''}';
    if (response.statusCode == 401 &&
        (code == 'GUEST_TOKEN_REQUIRED' || code == 'INVALID_GUEST_TOKEN')) {
      headers['X-Guest-Token'] = await ensureGuest(force: true);
      response = await send();
      root = _map(_responseData(response));
    } else if (response.statusCode == 401 && access &&
        (code == 'AUTH_REQUIRED' || code == 'INVALID_ACCESS_TOKEN')) {
      // Skip the refresh if another request already renewed the token.
      if (_refreshPending != null || headers['Authorization'] == 'Bearer $_accessToken') {
        await _refresh();
      }
      if (_accessToken == null) await login();
      headers['Authorization'] = 'Bearer $_accessToken';
      response = await send();
      root = _map(_responseData(response));
    }
    if (response.statusCode == null || response.statusCode! >= 400 || root['error'] == true) {
      throw _error(root, response.statusCode);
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

  Future<List<dynamic>> episodes(
    String id, {
    int page = 1,
    String search = '',
  }) =>
      _list(
        '/3/2/movie/episode/${Uri.encodeComponent(id)}',
        {'page': page, 'search': search},
        'episode',
      );

  /// Walks every episode page. After page 1, pages are fetched in small batches
  /// until one is empty, repeats, or is shorter than the first page.
  Future<List<dynamic>> episodeList(
    String id, {
    int page = 1,
    String search = '',
  }) =>
      episodes(id, page: page, search: search);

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
