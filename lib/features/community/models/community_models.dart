import 'package:cloud_firestore/cloud_firestore.dart';

enum CommunityRole { user, admin, superAdmin }

extension CommunityRoleX on CommunityRole {
  static CommunityRole fromString(String? value) {
    switch (value) {
      case 'super_admin':
        return CommunityRole.superAdmin;
      case 'admin':
        return CommunityRole.admin;
      default:
        return CommunityRole.user;
    }
  }

  String toValue() {
    switch (this) {
      case CommunityRole.superAdmin:
        return 'super_admin';
      case CommunityRole.admin:
        return 'admin';
      case CommunityRole.user:
        return 'user';
    }
  }
}

enum SanctionType {
  mute('Mute', 'mutedUntil', 'mute_user'),
  suspend('Suspend', 'suspendedUntil', 'suspend_user'),
  ban('Ban', 'bannedUntil', 'ban_user');

  const SanctionType(this.label, this.field, this.permission);
  final String label;
  final String field;
  final String permission;
}

class UserRoleInfo {
  final CommunityRole role;
  final List<String> permissions;

  const UserRoleInfo({
    this.role = CommunityRole.user,
    this.permissions = const [],
  });

  bool get isSuperAdmin => role == CommunityRole.superAdmin;
  bool get isAdmin => role == CommunityRole.admin || isSuperAdmin;

  bool hasPermission(String perm) {
    if (isSuperAdmin) return true;
    return role == CommunityRole.admin && permissions.contains(perm);
  }

  factory UserRoleInfo.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    if (!doc.exists) return const UserRoleInfo();
    final d = doc.data() ?? {};
    return UserRoleInfo(
      role: CommunityRoleX.fromString(d['role'] as String?),
      permissions: List<String>.from(d['permissions'] ?? const []),
    );
  }
}

class MessageReplyPreview {
  final String messageId;
  final String senderName;
  final String text;
  final String? imageUrl;

  const MessageReplyPreview({
    required this.messageId,
    required this.senderName,
    required this.text,
    this.imageUrl,
  });

  factory MessageReplyPreview.fromMap(Map<String, dynamic> map) {
    return MessageReplyPreview(
      messageId: map['messageId'] as String? ?? '',
      senderName: map['senderName'] as String? ?? 'User',
      text: map['text'] as String? ?? '',
      imageUrl: map['imageUrl'] as String?,
    );
  }

  Map<String, dynamic> toMap() => {
        'messageId': messageId,
        'senderName': senderName,
        'text': text,
        if (imageUrl != null) 'imageUrl': imageUrl,
      };
}

class CommunityChannel {
  final String id;
  final String name;
  final String slug;
  final String description;
  final String type; // general | anime | donghua | announcement | custom
  final String writeRole; // all | admin
  final int order;
  final bool isLocked;
  final String lastMessageText;
  final String lastSenderName;
  final DateTime? lastMessageAt;
  final List<String> pinnedMessageIds;

  const CommunityChannel({
    required this.id,
    required this.name,
    required this.slug,
    required this.description,
    required this.type,
    required this.writeRole,
    required this.order,
    required this.isLocked,
    required this.lastMessageText,
    required this.lastSenderName,
    this.lastMessageAt,
    this.pinnedMessageIds = const [],
  });

  factory CommunityChannel.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? {};
    return CommunityChannel(
      id: doc.id,
      name: d['name'] as String? ?? '',
      slug: d['slug'] as String? ?? doc.id,
      description: d['description'] as String? ?? '',
      type: d['type'] as String? ?? 'general',
      writeRole: d['writeRole'] as String? ?? 'all',
      order: (d['order'] as num?)?.toInt() ?? 0,
      isLocked: d['isLocked'] as bool? ?? false,
      lastMessageText: d['lastMessageText'] as String? ?? '',
      lastSenderName: d['lastSenderName'] as String? ?? '',
      lastMessageAt: (d['lastMessageAt'] as Timestamp?)?.toDate(),
      pinnedMessageIds: List<String>.from(d['pinnedMessageIds'] ?? const []),
    );
  }
}

class CommunityMessage {
  final String id;
  final String senderId;
  final String senderName;
  final String senderUsername;
  final String? senderAvatar;
  final String? senderTitleName;
  final bool isVerified;
  final String text;
  final String? imageUrl;
  final MessageReplyPreview? replyTo;
  final List<String> mentions;
  final Map<String, List<String>> reactions;
  final String? threadId;
  final int threadReplyCount;
  final int threadParticipantCount;
  final bool isEdited;
  final bool isDeleted;
  final String? deletedBy;
  final String? deletedByUsername;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const CommunityMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.senderUsername,
    this.senderAvatar,
    this.senderTitleName,
    this.isVerified = false,
    required this.text,
    this.imageUrl,
    this.replyTo,
    this.mentions = const [],
    this.reactions = const {},
    this.threadId,
    this.threadReplyCount = 0,
    this.threadParticipantCount = 0,
    this.isEdited = false,
    this.isDeleted = false,
    this.deletedBy,
    this.deletedByUsername,
    this.createdAt,
    this.updatedAt,
  });

  factory CommunityMessage.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? {};
    final rawReactions = d['reactions'] as Map<String, dynamic>? ?? {};
    final parsedReactions = <String, List<String>>{};
    rawReactions.forEach((k, v) {
      if (v is List) {
        parsedReactions[k] = v.map((e) => e.toString()).toList();
      }
    });

    return CommunityMessage(
      id: doc.id,
      senderId: d['senderId'] as String? ?? '',
      senderName: d['senderName'] as String? ?? 'User',
      senderUsername: d['senderUsername'] as String? ?? 'user',
      senderAvatar: d['senderAvatar'] as String?,
      senderTitleName: d['senderTitleName'] as String?,
      isVerified: d['isVerified'] as bool? ?? false,
      text: d['text'] as String? ?? '',
      imageUrl: d['imageUrl'] as String?,
      replyTo: d['replyTo'] is Map<String, dynamic>
          ? MessageReplyPreview.fromMap(d['replyTo'] as Map<String, dynamic>)
          : null,
      mentions: List<String>.from(d['mentions'] ?? const []),
      reactions: parsedReactions,
      threadId: d['threadId'] as String?,
      threadReplyCount: (d['threadReplyCount'] as num?)?.toInt() ?? 0,
      threadParticipantCount: (d['threadParticipantCount'] as num?)?.toInt() ?? 0,
      isEdited: d['isEdited'] as bool? ?? false,
      isDeleted: d['isDeleted'] as bool? ?? false,
      deletedBy: d['deletedBy'] as String?,
      deletedByUsername: d['deletedByUsername'] as String?,
      createdAt: (d['createdAt'] as Timestamp?)?.toDate(),
      updatedAt: (d['updatedAt'] as Timestamp?)?.toDate(),
    );
  }
}

class CommunityThread {
  final String id;
  final String channelId;
  final String parentMessageId;
  final String title;
  final String creatorId;
  final String status; // active | locked | archived | deleted
  final int replyCount;
  final List<String> participantIds;
  final DateTime? lastActivityAt;

  const CommunityThread({
    required this.id,
    required this.channelId,
    required this.parentMessageId,
    required this.title,
    required this.creatorId,
    this.status = 'active',
    this.replyCount = 0,
    this.participantIds = const [],
    this.lastActivityAt,
  });

  factory CommunityThread.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? {};
    return CommunityThread(
      id: doc.id,
      channelId: d['channelId'] as String? ?? '',
      parentMessageId: d['parentMessageId'] as String? ?? '',
      title: d['title'] as String? ?? '',
      creatorId: d['creatorId'] as String? ?? '',
      status: d['status'] as String? ?? 'active',
      replyCount: (d['replyCount'] as num?)?.toInt() ?? 0,
      participantIds: List<String>.from(d['participantIds'] ?? const []),
      lastActivityAt: (d['lastActivityAt'] as Timestamp?)?.toDate(),
    );
  }
}
