import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../core/auth/auth_service.dart';
import '../../../core/config/app_config.dart';
import '../../../core/security/network_security_guard.dart';
import '../models/nobar_models.dart';

enum NobarConnectionPhase { connecting, connected, reconnecting, disconnected }

sealed class NobarSocketEvent {
  const NobarSocketEvent();
}

class NobarPhaseEvent extends NobarSocketEvent {
  const NobarPhaseEvent(this.phase, {this.reason});
  final NobarConnectionPhase phase;
  final String? reason;
}

class NobarRoomStateEvent extends NobarSocketEvent {
  const NobarRoomStateEvent({
    required this.youSub,
    required this.isHost,
    required this.serverTimeMs,
    required this.room,
    required this.participants,
    required this.messages,
  });

  final String youSub;
  final bool isHost;
  final int serverTimeMs;
  final NobarRoomPreview room;
  final List<NobarParticipant> participants;
  final List<NobarChatMessage> messages;
}

class NobarSyncEvent extends NobarSocketEvent {
  const NobarSyncEvent({
    required this.action,
    required this.isPlaying,
    required this.positionMs,
    required this.durationMs,
    required this.speed,
    required this.episodeNumber,
    required this.serverTimeMs,
  });

  final String action;
  final bool isPlaying;
  final int positionMs;
  final int durationMs;
  final double speed;
  final int episodeNumber;
  final int serverTimeMs;
}

class NobarChatEvent extends NobarSocketEvent {
  const NobarChatEvent(this.message);
  final NobarChatMessage message;
}

class NobarParticipantsEvent extends NobarSocketEvent {
  const NobarParticipantsEvent(this.participants, this.viewerCount);
  final List<NobarParticipant> participants;
  final int viewerCount;
}

class NobarReactionEvent extends NobarSocketEvent {
  const NobarReactionEvent({
    required this.emoji,
    required this.senderName,
  });

  final String emoji;
  final String senderName;
}

class NobarTypingEvent extends NobarSocketEvent {
  const NobarTypingEvent({
    required this.userSub,
    required this.userName,
    required this.isTyping,
  });

  final String userSub;
  final String userName;
  final bool isTyping;
}

class NobarHostTransferredEvent extends NobarSocketEvent {
  const NobarHostTransferredEvent({
    required this.hostSub,
    required this.hostName,
    required this.systemMessage,
  });

  final String hostSub;
  final String hostName;
  final NobarChatMessage? systemMessage;
}

class NobarLatencyEvent extends NobarSocketEvent {
  const NobarLatencyEvent(this.rttMs);
  final int rttMs;
}

class NobarErrorEvent extends NobarSocketEvent {
  const NobarErrorEvent(this.code, this.message);
  final String code;
  final String message;
}

/// Real-time WebSocket client for `/nobar/ws/:code` with direct socket
/// enforcement, JWT refresh on reconnect, exponential backoff, and RTT ping.
class NobarSocketClient {
  NobarSocketClient({
    required this.roomCode,
    required this.displayName,
    required this.initialQuality,
    required this.authService,
  });

  final String roomCode;
  final String displayName;
  final String initialQuality;
  final AuthService authService;

  final StreamController<NobarSocketEvent> _events =
      StreamController<NobarSocketEvent>.broadcast();
  Stream<NobarSocketEvent> get events => _events.stream;

  WebSocket? _socket;
  HttpClient? _httpClient;
  StreamSubscription<dynamic>? _sub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  bool _disposed = false;
  bool _connecting = false;
  int _reconnectAttempts = 0;
  String? _youSub;

  static const int _maxReconnectAttempts = 5;

  /// Called when the app returns to foreground (`AppLifecycleState.resumed`)
  /// so a dropped/idle socket reconnects immediately without staying stuck on
  /// "Menyambungkan ulang...".
  Future<void> ensureConnected() async {
    if (_disposed) return;
    final sock = _socket;
    if (sock != null && sock.readyState == WebSocket.open) {
      _sendJson(<String, dynamic>{
        'type': 'ping',
        'clientTimeMs': DateTime.now().millisecondsSinceEpoch,
      });
      return;
    }
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    await connect(forceTokenRefresh: true);
  }

  Future<void> connect({bool forceTokenRefresh = false}) async {
    if (_disposed || _connecting || _socket?.readyState == WebSocket.open) return;
    _connecting = true;
    try {
      await _open(forceTokenRefresh);
    } catch (_) {
      _scheduleReconnect();
    } finally {
      _connecting = false;
    }
  }

  Future<void> _open(bool forceTokenRefresh) async {
    _emit(
      NobarPhaseEvent(
        _reconnectAttempts == 0
            ? NobarConnectionPhase.connecting
            : NobarConnectionPhase.reconnecting,
      ),
    );

    final security = await NetworkSecurityService.ensureSafe();
    if (_disposed) return;
    if (security.isBlocked) {
      _emit(NobarErrorEvent('SECURITY_BLOCKED', security.title));
      _emit(const NobarPhaseEvent(NobarConnectionPhase.disconnected));
      return;
    }

    final jwt = await authService.getIdToken(forceRefresh: forceTokenRefresh);
    if (_disposed) return;
    if (jwt == null || jwt.isEmpty) {
      _emit(
        const NobarErrorEvent(
          'AUTH_REQUIRED',
          'Sesi Google diperlukan untuk bergabung ke Nobar.',
        ),
      );
      _emit(const NobarPhaseEvent(NobarConnectionPhase.disconnected));
      return;
    }

    final base = Uri.parse(AppConfig.nobarBaseUrl);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = Uri(
      scheme: wsScheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '/nobar/ws/${Uri.encodeComponent(roomCode.trim().toUpperCase())}',
      queryParameters: <String, String>{
        'name': displayName,
        'quality': initialQuality,
      },
    );

    try {
      _httpClient?.close(force: true);
      final client = HttpClient();
      client.findProxy = (_) => 'DIRECT';
      client.connectionTimeout = const Duration(seconds: 10);
      _httpClient = client;

      final ws = await WebSocket.connect(
        wsUri.toString(),
        headers: <String, dynamic>{
          'X-App-Id': AppConfig.leviathanAppId,
          'Authorization': 'Bearer $jwt',
        },
        customClient: client,
      );

      if (_disposed) {
        await ws.close();
        return;
      }

      _socket = ws;
      _reconnectAttempts = 0;
      _emit(const NobarPhaseEvent(NobarConnectionPhase.connected));
      _startHeartbeat();

      _sub = ws.listen(
        _handleRawMessage,
        onError: (_) => _scheduleReconnect(),
        onDone: () {
          final code = ws.closeCode;
          // Do not retry on terminal server rejections (room missing/full/closed).
          if (code == 4004 || code == 4008 || code == 4009 || code == 4029) {
            _emit(
              NobarPhaseEvent(
                NobarConnectionPhase.disconnected,
                reason: ws.closeReason,
              ),
            );
            return;
          }
          _scheduleReconnect();
        },
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _startHeartbeat() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      _sendJson(<String, dynamic>{
        'type': 'ping',
        'clientTimeMs': DateTime.now().millisecondsSinceEpoch,
      });
    });
    // Send one initial ping right away to measure RTT quickly.
    _sendJson(<String, dynamic>{
      'type': 'ping',
      'clientTimeMs': DateTime.now().millisecondsSinceEpoch,
    });
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _pingTimer?.cancel();
    _sub?.cancel();
    _sub = null;
    _socket = null;

    if (_reconnectAttempts >= _maxReconnectAttempts) {
      _emit(
        const NobarPhaseEvent(
          NobarConnectionPhase.disconnected,
          reason: 'Koneksi Nobar terputus.',
        ),
      );
      return;
    }

    _reconnectAttempts += 1;
    final delaySec = (1 << (_reconnectAttempts - 1)).clamp(1, 8);
    _emit(const NobarPhaseEvent(NobarConnectionPhase.reconnecting));
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      connect(forceTokenRefresh: _reconnectAttempts >= 2);
    });
  }

  void _handleRawMessage(dynamic raw) {
    if (_disposed || raw is! String) return;
    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      data = decoded;
    } catch (_) {
      return;
    }

    final type = data['type'] as String? ?? '';
    switch (type) {
      case 'room_state':
        final youSub = (data['youSub'] as String?) ?? '';
        _youSub = youSub;
        final roomMap = data['room'] as Map<String, dynamic>? ?? const <String, dynamic>{};
        final rawParticipants = data['participants'] as List<dynamic>? ?? const <dynamic>[];
        final rawMessages = data['messages'] as List<dynamic>? ?? const <dynamic>[];
        _emit(
          NobarRoomStateEvent(
            youSub: youSub,
            isHost: data['isHost'] == true,
            serverTimeMs: (data['serverTimeMs'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch,
            room: NobarRoomPreview.fromJson(roomMap),
            participants: rawParticipants
                .whereType<Map<String, dynamic>>()
                .map((p) => NobarParticipant.fromJson(p, youSub: youSub))
                .toList(growable: false),
            messages: rawMessages
                .whereType<Map<String, dynamic>>()
                .map(NobarChatMessage.fromJson)
                .toList(growable: false),
          ),
        );
      case 'sync':
        _emit(
          NobarSyncEvent(
            action: (data['action'] as String?) ?? 'seek',
            isPlaying: data['isPlaying'] == true,
            positionMs: (data['positionMs'] as num?)?.toInt() ?? 0,
            durationMs: (data['durationMs'] as num?)?.toInt() ?? 0,
            speed: (data['speed'] as num?)?.toDouble() ?? 1.0,
            episodeNumber: (data['episodeNumber'] as num?)?.toInt() ?? 1,
            serverTimeMs: (data['serverTimeMs'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch,
          ),
        );
      case 'chat':
        final msg = data['message'];
        if (msg is Map<String, dynamic>) {
          _emit(NobarChatEvent(NobarChatMessage.fromJson(msg)));
        }
      case 'participants':
        final rawParticipants = data['participants'] as List<dynamic>? ?? const <dynamic>[];
        final list = rawParticipants
            .whereType<Map<String, dynamic>>()
            .map((p) => NobarParticipant.fromJson(p, youSub: _youSub))
            .toList(growable: false);
        _emit(
          NobarParticipantsEvent(
            list,
            (data['viewerCount'] as num?)?.toInt() ?? list.length,
          ),
        );
      case 'reaction':
        final emoji = data['emoji'] as String? ?? '';
        if (emoji.isNotEmpty) {
          _emit(
            NobarReactionEvent(
              emoji: emoji,
              senderName: (data['senderName'] as String?) ?? 'Penonton',
            ),
          );
        }
      case 'typing':
        _emit(
          NobarTypingEvent(
            userSub: (data['userSub'] as String?) ?? '',
            userName: (data['userName'] as String?) ?? '',
            isTyping: data['isTyping'] == true,
          ),
        );
      case 'host_transferred':
        final msg = data['message'];
        _emit(
          NobarHostTransferredEvent(
            hostSub: (data['hostSub'] as String?) ?? '',
            hostName: (data['hostName'] as String?) ?? 'Host',
            systemMessage:
                msg is Map<String, dynamic> ? NobarChatMessage.fromJson(msg) : null,
          ),
        );
      case 'pong':
        final clientTime = (data['clientTimeMs'] as num?)?.toInt();
        if (clientTime != null) {
          final rtt = (DateTime.now().millisecondsSinceEpoch - clientTime).clamp(1, 9999);
          _emit(NobarLatencyEvent(rtt));
        }
      case 'error':
        _emit(
          NobarErrorEvent(
            (data['code'] as String?) ?? 'WS_ERROR',
            (data['message'] as String?) ?? 'Terjadi kesalahan Nobar.',
          ),
        );
    }
  }

  void _sendJson(Map<String, dynamic> payload) {
    final sock = _socket;
    if (_disposed || sock == null || sock.readyState != WebSocket.open) return;
    try {
      sock.add(jsonEncode(payload));
    } catch (_) {
      // Ignore; onDone/onError will handle reconnect.
    }
  }

  void sendChat(String message) {
    final clean = message.trim();
    if (clean.isEmpty) return;
    _sendJson(<String, dynamic>{'type': 'chat', 'message': clean});
  }

  void sendReaction(String emoji) {
    _sendJson(<String, dynamic>{'type': 'reaction', 'emoji': emoji});
  }

  void sendTyping(bool isTyping) {
    _sendJson(<String, dynamic>{'type': 'typing', 'isTyping': isTyping});
  }

  void sendStatus({required String status, required String quality}) {
    _sendJson(<String, dynamic>{
      'type': 'status',
      'status': status,
      'quality': quality,
    });
  }

  void sendSync({
    required String action,
    required int positionMs,
    int? durationMs,
    double? speed,
    int? episodeNumber,
  }) {
    _sendJson(<String, dynamic>{
      'type': 'sync',
      'action': action,
      'positionMs': positionMs,
      if (durationMs != null && durationMs > 0) 'durationMs': durationMs,
      if (speed != null) 'speed': speed,
      if (episodeNumber != null) 'episodeNumber': episodeNumber,
    });
  }

  void _emit(NobarSocketEvent event) {
    if (!_disposed && !_events.isClosed) {
      _events.add(event);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pingTimer?.cancel();
    _reconnectTimer?.cancel();
    _sub?.cancel();
    _socket?.close(WebSocketStatus.normalClosure, 'client_closed');
    _httpClient?.close(force: true);
    _events.close();
  }
}
