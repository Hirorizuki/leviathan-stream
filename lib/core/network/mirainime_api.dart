// Port dari mirainime.js (MIRAINIME SCRAPER) by JH a.k.a Dhika — FIONY BOT.
// Kesayangan: Fiony Alveria♡. Dipakai dengan izin; jangan hapus kredit ini.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../config/app_config.dart';

/// HTTP client Mirainime: cookie sesi, jeda antar request, retry, dan cache
/// pendek. Tidak pernah mengirim token Firebase ke host pihak ketiga.
class MirainimeApi {
  MirainimeApi([Dio? dio]) : _dio = dio ?? _createDio();

  static const String userAgent =
      'Mozilla/5.0 (Linux; Android 13; 23021RAA2Y Build/TKQ1.221114.001) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/147.0.0.0 '
      'Mobile Safari/537.36';

  static const Duration _minGap = Duration(milliseconds: 300);
  static const Duration _cacheTtl = Duration(seconds: 60);
  static const int _maxCacheEntries = 40;
  static const int _retries = 2;

  final Dio _dio;
  final Map<String, String> _cookies = <String, String>{};
  final Map<String, (DateTime, Future<String>)> _cache =
      <String, (DateTime, Future<String>)>{};
  DateTime _nextSlot = DateTime.fromMillisecondsSinceEpoch(0);

  static Dio _createDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
      ),
    );
    final adapter = dio.httpClientAdapter;
    if (!kIsWeb && adapter is IOHttpClientAdapter) {
      adapter.createHttpClient = () => HttpClient()
        ..findProxy = ((_) => 'DIRECT')
        ..maxConnectionsPerHost = 4
        ..connectionTimeout = const Duration(seconds: 10);
    }
    return dio;
  }

  static Uri get baseUri => Uri.parse('${AppConfig.leviathanBaseUrl}/');

  static String absolute(String url) => baseUri.resolve(url).toString();

  /// GET HTML publik; request identik yang berdekatan digabung.
  Future<String> page(String path) {
    final hit = _cache[path];
    if (hit != null && DateTime.now().difference(hit.$1) < _cacheTtl) {
      return hit.$2;
    }
    final future = fetch(path).onError<Object>((error, stack) {
      _cache.remove(path);
      Error.throwWithStackTrace(error, stack);
    });
    _cache.remove(path);
    _cache[path] = (DateTime.now(), future);
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    return future;
  }

  /// GET tanpa cache (halaman episode, endpoint bertoken).
  Future<String> fetch(
    String path, {
    String? referer,
    String? streamToken,
    bool json = false,
  }) async {
    final uri = baseUri.resolve(path);
    if (uri.host != baseUri.host || uri.scheme != 'https') {
      throw ArgumentError('Host di luar Mirainime ditolak: ${uri.host}');
    }

    for (var attempt = 0;; attempt++) {
      await _throttle();
      final Response<String> response;
      try {
        response = await _dio.getUri<String>(
          uri,
          options: Options(headers: _headers(referer, streamToken, json)),
        );
      } on DioException {
        if (attempt >= _retries) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 600 << attempt));
        continue;
      }

      _storeCookies(response.headers);
      final status = response.statusCode ?? 0;
      final body = response.data ?? '';

      if (_isChallenge(status, body)) {
        throw _error(response, 'Mirainime menahan request (challenge Cloudflare).');
      }
      if ((status == 429 || status >= 500) && attempt < _retries) {
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
        continue;
      }
      if (status != 200) throw _error(response, 'Mirainime HTTP $status di ${uri.path}');
      return body;
    }
  }

  Map<String, String> _headers(String? referer, String? token, bool json) =>
      <String, String>{
        'User-Agent': userAgent,
        'Accept': json
            ? 'application/json'
            : 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'id-ID,id;q=0.9',
        'Referer': referer == null ? baseUri.toString() : absolute(referer),
        if (json) 'X-Requested-With': 'XMLHttpRequest',
        if (token != null) 'X-Stream-Token': token,
        if (_cookies.isNotEmpty)
          'Cookie': _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
      };

  Future<void> _throttle() async {
    final now = DateTime.now();
    final slot = _nextSlot.isAfter(now) ? _nextSlot : now;
    _nextSlot = slot.add(_minGap);
    final wait = slot.difference(now);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
  }

  void _storeCookies(Headers headers) {
    for (final raw in headers['set-cookie'] ?? const <String>[]) {
      final pair = raw.split(';').first;
      final i = pair.indexOf('=');
      if (i > 0) {
        _cookies[pair.substring(0, i).trim()] = pair.substring(i + 1).trim();
      }
    }
  }

  static bool _isChallenge(int status, String body) =>
      const <int>[403, 429, 503].contains(status) &&
      RegExp(
        r'just a moment|cf-chl|challenge-platform|attention required',
        caseSensitive: false,
      ).hasMatch(body);

  static DioException _error(Response<String> response, String message) =>
      DioException(
        requestOptions: response.requestOptions,
        response: response,
        type: DioExceptionType.badResponse,
        message: message,
      );
}
