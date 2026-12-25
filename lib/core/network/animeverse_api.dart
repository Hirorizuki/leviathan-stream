import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' show md5;
import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';

import '../config/app_config.dart';

typedef _Session = ({String id, String passphrase, int expiresAt});

/// Klien Animeverse (port dari animelovers.mjs).
class AnimeverseApi {
  final Dio _dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.leviathanBaseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
      responseType: ResponseType.plain,
      validateStatus: (_) => true,
    ),
  );
  final _aes = AesCbc.with256bits(macAlgorithm: MacAlgorithm.empty);
  Future<_Session>? _session;

  /// Format OpenSSL: "Salted__" + salt + AES-256-CBC, kunci dari MD5.
  Future<SecretKey> _key(String pass, List<int> salt, List<int> iv) async {
    final secret = utf8.encode(pass);
    var previous = <int>[];
    final out = <int>[];
    while (out.length < 48) {
      previous = md5.convert([...previous, ...secret, ...salt]).bytes;
      out.addAll(previous);
    }
    iv.setAll(0, out.sublist(32, 48));
    return SecretKey(out.sublist(0, 32));
  }

  Future<String> _encrypt(String pass, Object body) async {
    final random = Random.secure();
    final salt = List<int>.generate(8, (_) => random.nextInt(256));
    final iv = List<int>.filled(16, 0);
    final key = await _key(pass, salt, iv);
    final box = await _aes.encrypt(
      utf8.encode(jsonEncode(body)),
      secretKey: key,
      nonce: iv,
    );
    return base64Encode([...utf8.encode('Salted__'), ...salt, ...box.cipherText]);
  }

  Future<dynamic> _decode(String pass, String text) async {
    var plain = text;
    try {
      final raw = base64Decode(text.trim());
      if (raw.length >= 32 && latin1.decode(raw.sublist(0, 8)) == 'Salted__') {
        final iv = List<int>.filled(16, 0);
        final key = await _key(pass, raw.sublist(8, 16), iv);
        plain = utf8.decode(
          await _aes.decrypt(
            SecretBox(raw.sublist(16), nonce: iv, mac: Mac.empty),
            secretKey: key,
          ),
        );
      }
    } on FormatException {
      // Bukan base64: server membalas JSON biasa.
    }
    try {
      return jsonDecode(plain);
    } on FormatException {
      return null;
    }
  }

  Future<_Session> _handshake() async {
    final x25519 = X25519();
    final pair = await x25519.newKeyPair();
    final clientPub = (await pair.extractPublicKey()).bytes;
    final res = await _dio.post<String>(
      '/auth/handshake',
      data: await _encrypt(AppConfig.animeverseKey, {
        'client_public_key': base64Encode(clientPub),
      }),
      options: Options(
        contentType: 'application/json',
        headers: {'X-Enc-Ver': '2'},
      ),
    );
    final body = await _decode(AppConfig.animeverseKey, res.data ?? '');
    if (body is! Map || body['success'] != true) {
      throw _error('/auth/handshake', res.statusCode, 'Handshake gagal');
    }
    final data = body['data'] as Map;
    final serverPub = base64Decode('${data['server_public_key']}');
    final shared = await x25519.sharedSecretKey(
      keyPair: pair,
      remotePublicKey: SimplePublicKey(serverPub, type: KeyPairType.x25519),
    );
    final derived = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      nonce: [...clientPub, ...serverPub],
      info: utf8.encode('anilovers-enc-session-v3'),
    );
    return (
      id: '${data['session_id']}',
      passphrase: base64Encode(await derived.extractBytes()),
      expiresAt: (data['expires_at'] as num).toInt() * 1000,
    );
  }

  Future<_Session> _current() async {
    final pending = _session ??= _handshake();
    try {
      final session = await pending;
      final left = session.expiresAt - DateTime.now().millisecondsSinceEpoch;
      if (left > 120000) return session;
    } catch (_) {
      if (identical(_session, pending)) _session = null;
      rethrow;
    }
    if (identical(_session, pending)) _session = null;
    return _current();
  }

  Future<dynamic> get(String path, [Map<String, dynamic>? query]) async {
    for (var attempt = 0; ; attempt++) {
      final session = await _current();
      final res = await _dio.get<String>(
        path,
        queryParameters: query,
        options: Options(
          headers: {'X-Enc-Ver': '3', 'X-Enc-Session': session.id},
        ),
      );
      final body = await _decode(session.passphrase, res.data ?? '');
      final expired = res.statusCode == 428 ||
          (body is Map &&
              body['error'] is Map &&
              body['error']['code'] == 'ENC_SESSION_REQUIRED');
      if (expired && attempt == 0) {
        _session = null;
        continue;
      }
      if (body is! Map || body['success'] == false) {
        throw _error(path, res.statusCode, 'Sumber data sedang bermasalah.');
      }
      return body['data'];
    }
  }

  DioException _error(String path, int? status, String message) {
    final options = RequestOptions(path: path);
    return DioException(
      requestOptions: options,
      response: Response<dynamic>(requestOptions: options, statusCode: status),
      type: DioExceptionType.badResponse,
      message: message,
    );
  }
}
