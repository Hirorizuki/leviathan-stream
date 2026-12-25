import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import '../security/network_security_guard.dart';
import 'animeverse_adapter.dart';

/// Dio client untuk `/anime/*`, dijawab oleh Animeverse, dengan pemeriksaan VPN/Proxy.
final leviathanDioProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(baseUrl: AppConfig.leviathanBaseUrl));
  final adapter = AnimeverseAdapter();

  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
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
        try {
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: await adapter.handle(options),
            ),
          );
        } on DioException catch (error) {
          handler.reject(error.copyWith(requestOptions: options));
        } catch (error, stackTrace) {
          handler.reject(
            DioException(
              requestOptions: options,
              error: error,
              stackTrace: stackTrace,
              message: 'Gagal memproses respons Animeverse.',
            ),
          );
        }
      },
    ),
  );

  return dio;
});
