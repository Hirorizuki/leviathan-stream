import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../config/app_config.dart';

/// Raw HTTP client for the Animok v3 API (anonymous endpoints only).
/// Never attaches the app's Firebase token: Animok is a third-party host.
class AnimokApi {
  AnimokApi() {
    final adapter = _dio.httpClientAdapter;
    if (!kIsWeb && adapter is IOHttpClientAdapter) {
      adapter.createHttpClient = () {
        final client = HttpClient();
        client.findProxy = (_) => 'DIRECT';
        client.maxConnectionsPerHost = 6;
        client.idleTimeout = const Duration(seconds: 90);
        client.connectionTimeout = const Duration(seconds: 8);
        return client;
      };
    }
  }

  static const String userAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  static const Duration _cacheTtl = Duration(seconds: 60);
  static const int _maxCacheEntries = 80;

  final Dio _dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.leviathanBaseUrl,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 20),
      headers: const <String, String>{
        'Accept': 'application/json',
        'User-Agent': userAgent,
      },
      responseType: ResponseType.plain,
      validateStatus: (_) => true,
    ),
  );

  final Map<String, (DateTime, Future<dynamic>)> _cache =
      <String, (DateTime, Future<dynamic>)>{};

  /// Short-lived cache that also coalesces identical in-flight requests.
  Future<dynamic> get(String path, [Map<String, dynamic>? query]) {
    final key = '$path?${query ?? const <String, dynamic>{}}';
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < _cacheTtl) {
      return hit.$2;
    }
    final future = _fetch(path, query).onError<Object>((error, stack) {
      _cache.remove(key);
      Error.throwWithStackTrace(error, stack);
    });
    _cache.remove(key);
    _cache[key] = (DateTime.now(), future);
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    return future;
  }

  Future<dynamic> _fetch(String path, Map<String, dynamic>? query) async {
    Response<String> response;
    try {
      response = await _dio.get<String>(path, queryParameters: query);
    } on DioException {
      response = await _dio.get<String>(path, queryParameters: query);
    }

    final status = response.statusCode ?? 0;
    final body = response.data ?? '';
    Never fail(String message, [int? code]) {
      throw DioException(
        requestOptions: response.requestOptions,
        response: Response<dynamic>(
          requestOptions: response.requestOptions,
          statusCode: code ?? status,
        ),
        type: DioExceptionType.badResponse,
        message: message,
      );
    }

    if (status == 403 && body.contains('error code: 1010')) {
      fail('Animok diblokir Cloudflare (error 1010).');
    }
    dynamic data;
    try {
      data = jsonDecode(body);
    } on FormatException {
      fail(
        'Respons Animok bukan JSON (HTTP $status).',
        status >= 400 ? status : 502,
      );
    }
    if (status >= 400) fail('Animok HTTP $status');
    if (data is Map && data['success'] == false) {
      fail('${data['message'] ?? data['error'] ?? 'Permintaan gagal'}', 404);
    }
    return data;
  }
}
