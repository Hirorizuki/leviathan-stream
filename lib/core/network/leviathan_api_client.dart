import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_service.dart';
import '../config/app_config.dart';
import '../security/network_security_guard.dart';

/// Creates the Dio client wired for `leviathan-proxy`:
/// - `Authorization: Bearer <Firebase JWT>`: verified by the Vercel proxy
///   against `FIREBASE_PROJECT_ID=leviathan-stream` (`REQUIRE_AUTH=true`).
/// - `X-App-Id`: optional; only attached when `OMNIFY_APP_ID` is supplied.
/// - Anti-Proxy / Anti-VPN: forces DIRECT sockets and rejects requests while
///   any VPN, Proxy, or traffic-capture tunnel (e.g. Reqable) is active.
final leviathanDioProvider = Provider<Dio>((ref) {
  final authService = ref.watch(authServiceProvider);

  final dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.leviathanBaseUrl,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 18),
      headers: const <String, String>{
        'Accept': 'application/json',
      },
    ),
  );

  if (!kIsWeb) {
    final adapter = dio.httpClientAdapter;
    if (adapter is IOHttpClientAdapter) {
      adapter.createHttpClient = () {
        final client = HttpClient();
        // Force direct connections, bypassing any OS HTTP/HTTPS proxy.
        client.findProxy = (_) => 'DIRECT';
        client.maxConnectionsPerHost = 12;
        // Keep sockets warm longer so a paused→resume action reuses the TLS
        // session instead of paying a fresh ~75ms handshake per request.
        client.idleTimeout = const Duration(seconds: 90);
        client.connectionTimeout = const Duration(seconds: 8);
        return client;
      };
    }
  }

  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        final targetUri = options.uri;
        if (targetUri.scheme.toLowerCase() != 'https' ||
            targetUri.host.trim().isEmpty) {
          return handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              message: 'Koneksi API harus menggunakan HTTPS.',
            ),
          );
        }
        final security = await NetworkSecurityService.ensureSafe();
        if (security.isBlocked) {
          return handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              error: NetworkSecurityBlockedException(security),
              message: security.title,
            ),
          );
        }
        final jwt = await authService.getIdToken();
        if (authService.isFirebaseReady && (jwt == null || jwt.isEmpty)) {
          return handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              message: 'Sesi Google diperlukan sebelum mengakses API.',
            ),
          );
        }
        if (AppConfig.leviathanAppId.trim().isNotEmpty) {
          options.headers.putIfAbsent(
              'X-App-Id', () => AppConfig.leviathanAppId.trim());
        }
        if (jwt != null && jwt.isNotEmpty) {
          options.headers['Authorization'] = 'Bearer $jwt';
        }
        handler.next(options);
      },
      onError: (error, handler) async {
        final request = error.requestOptions;
        final isUnauthorized = error.response?.statusCode == 401;
        final alreadyRetried = request.extra['_jwtRetried'] == true;

        if (isUnauthorized && !alreadyRetried) {
          final freshToken = await authService.getIdToken(forceRefresh: true);
          if (freshToken != null && freshToken.isNotEmpty) {
            request.extra['_jwtRetried'] = true;
            request.headers['Authorization'] = 'Bearer $freshToken';
            try {
              final retried = await dio.fetch<dynamic>(request);
              return handler.resolve(retried);
            } on DioException catch (retryError) {
              return handler.next(retryError);
            }
          }
        }
        handler.next(error);
      },
    ),
  );

  return dio;
});
