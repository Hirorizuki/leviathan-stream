import '../../../core/models/anime_models.dart';

enum NobarRoomPrivacy { publicRoom, privateCode }

enum NobarRole { host, guest }

enum NobarSyncStatus { activeHost, synced, buffering }

String formatNobarDurationMs(int ms) {
  final safeSeconds = (ms / 1000).floor().clamp(0, 86400);
  final hours = safeSeconds ~/ 3600;
  final minutes = (safeSeconds % 3600) ~/ 60;
  final seconds = safeSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}';
  return '${two(minutes)}:${two(seconds)}';
}

String formatNobarClockMs(int epochMs) {
  if (epochMs <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
  return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

class NobarQuotaInfo {
  const NobarQuotaInfo({
    required this.activeRooms,
    required this.maxRooms,
    required this.maxParticipants,
  });

  final int activeRooms;
  final int maxRooms;
  final int maxParticipants;

  factory NobarQuotaInfo.fromJson(Map<String, dynamic> json) {
    return NobarQuotaInfo(
      activeRooms: (json['activeRooms'] as num?)?.toInt() ?? 0,
      maxRooms: (json['maxRooms'] as num?)?.toInt() ?? 15,
      maxParticipants: (json['maxParticipants'] as num?)?.toInt() ?? 20,
    );
  }
}

class NobarRoomPreview {
  const NobarRoomPreview({
    required this.code,
    required this.roomName,
    required this.animeId,
    required this.animeTitle,
    required this.episodeNumber,
    required this.hostName,
    required this.viewerCount,
    required this.maxParticipants,
    required this.positionMs,
    required this.durationMs,
    required this.isPlaying,
    required this.speed,
    required this.privacy,
    required this.category,
    this.posterUrl,
    this.bannerUrl,
  });

  final String code;
  final String roomName;
  final String animeId;
  final String animeTitle;
  final int episodeNumber;
  final String hostName;
  final int viewerCount;
  final int maxParticipants;
  final int positionMs;
  final int durationMs;
  final bool isPlaying;
  final double speed;
  final NobarRoomPrivacy privacy;
  final String category; // 'ongoing' | 'movie'
  final String? posterUrl;
  final String? bannerUrl;

  bool get isPrivate => privacy == NobarRoomPrivacy.privateCode;
  String get positionLabel => formatNobarDurationMs(positionMs);
  String get durationLabel =>
      durationMs > 0 ? formatNobarDurationMs(durationMs) : '24:00';

  factory NobarRoomPreview.fromJson(Map<String, dynamic> json) {
    final rawPrivacy = (json['privacy'] as String?)?.toLowerCase();
    return NobarRoomPreview(
      code: (json['code'] as String?) ?? '',
      roomName: (json['roomName'] as String?) ?? '',
      animeId: (json['animeId'] as String?) ?? '',
      animeTitle: (json['animeTitle'] as String?) ?? '',
      episodeNumber: (json['episodeNumber'] as num?)?.toInt() ?? 1,
      hostName: (json['hostName'] as String?) ?? 'Host',
      viewerCount: (json['viewerCount'] as num?)?.toInt() ?? 0,
      maxParticipants: (json['maxParticipants'] as num?)?.toInt() ?? 20,
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      isPlaying: json['isPlaying'] == true,
      speed: (json['speed'] as num?)?.toDouble() ?? 1.0,
      privacy: rawPrivacy == 'private'
          ? NobarRoomPrivacy.privateCode
          : NobarRoomPrivacy.publicRoom,
      category: (json['category'] as String?) == 'movie' ? 'movie' : 'ongoing',
      posterUrl: json['posterUrl'] as String?,
      bannerUrl: json['bannerUrl'] as String?,
    );
  }
}

class NobarRoomsListing {
  const NobarRoomsListing({
    required this.rooms,
    required this.quota,
  });

  final List<NobarRoomPreview> rooms;
  final NobarQuotaInfo quota;

  factory NobarRoomsListing.fromJson(Map<String, dynamic> json) {
    final rawRooms = json['rooms'] as List<dynamic>? ?? const <dynamic>[];
    final quotaMap = json['quota'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    return NobarRoomsListing(
      rooms: rawRooms
          .whereType<Map<String, dynamic>>()
          .map(NobarRoomPreview.fromJson)
          .toList(growable: false),
      quota: NobarQuotaInfo.fromJson(quotaMap),
    );
  }
}

class NobarChatMessage {
  const NobarChatMessage({
    required this.id,
    required this.senderName,
    required this.message,
    required this.timeLabel,
    this.senderSub = '',
    this.isHost = false,
    this.isSystem = false,
    this.avatarColorValue = 0xFF253047,
  });

  final String id;
  final String senderSub;
  final String senderName;
  final String message;
  final String timeLabel;
  final bool isHost;
  final bool isSystem;
  final int avatarColorValue;

  String get initial {
    final trimmed = senderName.trim();
    return trimmed.isNotEmpty ? trimmed[0].toUpperCase() : 'O';
  }

  factory NobarChatMessage.fromJson(Map<String, dynamic> json) {
    final isSystem = json['isSystem'] == true;
    final sentAtMs = (json['sentAtMs'] as num?)?.toInt() ?? 0;
    return NobarChatMessage(
      id: (json['id'] as String?) ?? '${DateTime.now().microsecondsSinceEpoch}',
      senderSub: (json['senderSub'] as String?) ?? '',
      senderName: (json['senderName'] as String?) ?? 'Penonton',
      message: (json['message'] as String?) ?? '',
      timeLabel: isSystem ? '' : formatNobarClockMs(sentAtMs),
      isHost: json['isHost'] == true,
      isSystem: isSystem,
      avatarColorValue: (json['avatarColorValue'] as num?)?.toInt() ?? 0xFF253047,
    );
  }
}

class NobarParticipant {
  const NobarParticipant({
    required this.userSub,
    required this.name,
    required this.quality,
    required this.status,
    required this.avatarColorValue,
    this.isHost = false,
    this.isYou = false,
  });

  final String userSub;
  final String name;
  final String quality;
  final NobarSyncStatus status;
  final int avatarColorValue;
  final bool isHost;
  final bool isYou;

  String get displayName => isYou ? '$name (Kamu)' : name;

  String get subtitle =>
      isHost ? 'Host · Pengendali pemutar' : 'Peserta · $quality';

  String get initial {
    final trimmed = name.trim();
    return trimmed.isNotEmpty ? trimmed[0].toUpperCase() : 'O';
  }

  factory NobarParticipant.fromJson(
    Map<String, dynamic> json, {
    required String? youSub,
  }) {
    final sub = (json['userSub'] as String?) ?? '';
    final isHost = json['isHost'] == true;
    final rawStatus = (json['status'] as String?) ?? 'synced';
    final status = isHost
        ? NobarSyncStatus.activeHost
        : rawStatus == 'buffering'
            ? NobarSyncStatus.buffering
            : NobarSyncStatus.synced;
    return NobarParticipant(
      userSub: sub,
      name: (json['name'] as String?) ?? 'Penonton',
      quality: (json['quality'] as String?) ?? 'Auto',
      status: status,
      avatarColorValue: (json['avatarColorValue'] as num?)?.toInt() ?? 0xFF253047,
      isHost: isHost,
      isYou: youSub != null && youSub.isNotEmpty && sub == youSub,
    );
  }
}

class NobarCreateSelection {
  const NobarCreateSelection({
    required this.anime,
    required this.episodeNumber,
    required this.roomName,
    required this.privacy,
  });

  final AnimeItem anime;
  final int episodeNumber;
  final String roomName;
  final NobarRoomPrivacy privacy;
}

class NobarPlayerArgs {
  const NobarPlayerArgs({
    required this.roomCode,
    this.roomName = '',
    required this.animeId,
    required this.animeTitle,
    required this.episodeNumber,
    required this.hostName,
    required this.initialRole,
    required this.privacy,
    this.viewerCount = 1,
    this.posterUrl,
    this.bannerUrl,
    this.adoptedPlayback,
  });

  final String roomCode;
  final String roomName;
  final String animeId;
  final String animeTitle;
  final int episodeNumber;
  final String hostName;
  final NobarRole initialRole;
  final NobarRoomPrivacy privacy;
  final int viewerCount;
  final String? posterUrl;
  final String? bannerUrl;
  final Object? adoptedPlayback;

  String get displayRoomTitle =>
      roomName.trim().isNotEmpty ? roomName.trim() : 'Room $roomCode';

  NobarPlayerArgs copyWith({
    int? episodeNumber,
    String? hostName,
    NobarRole? initialRole,
    int? viewerCount,
    Object? adoptedPlayback,
  }) {
    return NobarPlayerArgs(
      roomCode: roomCode,
      roomName: roomName,
      animeId: animeId,
      animeTitle: animeTitle,
      episodeNumber: episodeNumber ?? this.episodeNumber,
      hostName: hostName ?? this.hostName,
      initialRole: initialRole ?? this.initialRole,
      privacy: privacy,
      viewerCount: viewerCount ?? this.viewerCount,
      posterUrl: posterUrl,
      bannerUrl: bannerUrl,
      adoptedPlayback: adoptedPlayback ?? this.adoptedPlayback,
    );
  }
}
