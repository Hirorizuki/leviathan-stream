import 'dart:io';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Penyimpanan gambar di Supabase Storage (bucket publik `media`), dengan
/// login Firebase. Nama variabelnya sengaja beda dari SUPABASE_URL supaya
/// tidak ikut mengaktifkan penyimpanan data tontonan di Supabase.
class MediaStorage {
  MediaStorage._();
  static final instance = MediaStorage._();

  static const _url = String.fromEnvironment('MEDIA_SUPABASE_URL');
  static const _key = String.fromEnvironment('MEDIA_SUPABASE_ANON_KEY');
  static const maxBytes = 1024 * 1024; // sama dengan batas bucket

  final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );

  String get _base => _url.trim().replaceAll(RegExp(r'/+$'), '');
  String get _publicPrefix => '$_base/storage/v1/object/public/media/';

  Future<Map<String, String>> _headers() async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (token == null) throw StateError('Login dulu.');
    return {'apikey': _key, 'Authorization': 'Bearer $token'};
  }

  /// Unggah JPEG ke folder milik pengguna, kembalikan URL publiknya.
  /// [kind]: `avatar` atau `chat`.
  Future<String> upload(File file, String kind) async {
    if (_base.isEmpty || _key.isEmpty) {
      throw StateError('Penyimpanan gambar belum dikonfigurasi di build ini.');
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Login dulu.');
    final bytes = await file.readAsBytes();
    if (bytes.length > maxBytes) throw StateError('Gambar lebih dari 1 MB.');
    final path = '$uid/$kind-${DateTime.now().millisecondsSinceEpoch}.jpg';
    try {
      await _dio.post<void>(
        '$_base/storage/v1/object/media/$path',
        data: bytes,
        options: Options(
          contentType: 'image/jpeg',
          headers: {...await _headers(), 'content-length': bytes.length},
        ),
      );
    } on DioException catch (e) {
      throw StateError(
        'Unggah gagal (${e.response?.statusCode ?? 'jaringan'}): '
        '${e.response?.data ?? e.message}',
      );
    }
    return '$_publicPrefix$path';
  }
}
