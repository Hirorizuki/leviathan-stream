import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/leviathan_api_client.dart';
import '../models/nobar_models.dart';

class NobarApiException implements Exception {
  const NobarApiException({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  bool get isPlanLocked =>
      code == 'NOBAR_PLAN_REQUIRED' || code == 'MOBILE_AUTH_REQUIRED';

  String get userMessage {
    switch (code) {
      case 'NOBAR_PLAN_REQUIRED':
        return 'Fitur Nobar belum tersedia saat ini.';
      case 'MOBILE_AUTH_REQUIRED':
        return 'Masuk ke akunmu untuk memakai fitur Nobar.';
      default:
        return message;
    }
  }

  @override
  String toString() => userMessage;
}

class NobarApiService {
  NobarApiService(this._dio);

  Options get _nobar =>
      Options(headers: <String, dynamic>{'X-App-Id': AppConfig.nobarAppId});

  final Dio _dio;

  NobarApiException _extractError(DioException err, String fallback) {
    final data = err.response?.data;
    if (data is Map<String, dynamic>) {
      final errorObj = data['error'];
      if (errorObj is Map<String, dynamic>) {
        final code = (errorObj['code'] as String?) ?? 'NOBAR_ERROR';
        final message = (errorObj['message'] as String?) ?? fallback;
        return NobarApiException(code: code, message: message);
      }
    }
    return NobarApiException(
      code: 'NETWORK_ERROR',
      message: err.message?.trim().isNotEmpty == true ? err.message! : fallback,
    );
  }

  Future<NobarRoomsListing> fetchPublicRooms({String? filter}) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '${AppConfig.nobarBaseUrl}/nobar/rooms',
        options: _nobar,
        queryParameters: filter != null && filter.isNotEmpty
            ? <String, dynamic>{'filter': filter}
            : null,
      );
      final data = res.data?['data'];
      if (data is Map<String, dynamic>) {
        return NobarRoomsListing.fromJson(data);
      }
      return const NobarRoomsListing(
        rooms: <NobarRoomPreview>[],
        quota: NobarQuotaInfo(activeRooms: 0, maxRooms: 15, maxParticipants: 20),
      );
    } on DioException catch (e) {
      throw _extractError(e, 'Gagal memuat daftar room Nobar.');
    }
  }

  Future<NobarRoomPreview> createRoom({
    required String hostName,
    required String roomName,
    required String animeId,
    required String animeTitle,
    required int episodeNumber,
    required NobarRoomPrivacy privacy,
    required String category,
    String? posterUrl,
    String? bannerUrl,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '${AppConfig.nobarBaseUrl}/nobar/rooms',
        options: _nobar,
        data: <String, dynamic>{
          'hostName': hostName,
          'roomName': roomName,
          'animeId': animeId,
          'animeTitle': animeTitle,
          'episodeNumber': episodeNumber,
          'privacy': privacy == NobarRoomPrivacy.privateCode ? 'private' : 'public',
          'category': category,
          if (posterUrl != null && posterUrl.isNotEmpty) 'posterUrl': posterUrl,
          if (bannerUrl != null && bannerUrl.isNotEmpty) 'bannerUrl': bannerUrl,
        },
      );
      final data = res.data?['data'];
      if (data is Map<String, dynamic>) {
        return NobarRoomPreview.fromJson(data);
      }
      throw const NobarApiException(
        code: 'INVALID_RESPONSE',
        message: 'Respon server tidak valid saat membuat room.',
      );
    } on DioException catch (e) {
      throw _extractError(e, 'Gagal membuat room Nobar.');
    }
  }

  Future<NobarRoomPreview> getRoomByCode(String code) async {
    final normalized = code.trim().toUpperCase();
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '${AppConfig.nobarBaseUrl}/nobar/rooms/${Uri.encodeComponent(normalized)}',
        options: _nobar,
      );
      final data = res.data?['data'];
      if (data is Map<String, dynamic>) {
        return NobarRoomPreview.fromJson(data);
      }
      throw const NobarApiException(
        code: 'ROOM_NOT_FOUND',
        message: 'Room tidak ditemukan.',
      );
    } on DioException catch (e) {
      throw _extractError(e, 'Room tidak ditemukan atau sudah ditutup.');
    }
  }
}

final nobarApiServiceProvider = Provider<NobarApiService>((ref) {
  final dio = ref.watch(leviathanDioProvider);
  return NobarApiService(dio);
});

final nobarRoomsProvider = FutureProvider.autoDispose<NobarRoomsListing>((ref) {
  return ref.watch(nobarApiServiceProvider).fetchPublicRooms();
});
