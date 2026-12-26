import 'dart:async';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../../core/data/media_storage.dart';
import '../models/community_models.dart';
import '../widgets/mentions.dart';
import 'title_service.dart';

class CommunityRepository {
  CommunityRepository({
    FirebaseFirestore? firestore,
  }) : _db = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  static const int pageSize = 30;
  static const int maxImageBytes = 5 * 1024 * 1024; // 5 MB

  Stream<List<CommunityChannel>> watchChannels() {
    return _db
        .collection('community_channels')
        .orderBy('order')
        .snapshots()
        .map((snap) => snap.docs.map(CommunityChannel.fromDoc).toList());
  }

  Stream<List<CommunityMessage>> watchMessages(
    String channelId, {
    int limit = pageSize,
  }) {
    return _db
        .collection('community_channels')
        .doc(channelId)
        .collection('messages')
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snap) => snap.docs.map(CommunityMessage.fromDoc).toList());
  }

  Stream<UserRoleInfo> watchUserRole(String uid) {
    if (uid.isEmpty) return Stream.value(const UserRoleInfo());
    return _db
        .collection('user_roles')
        .doc(uid)
        .snapshots()
        .map(UserRoleInfo.fromDoc);
  }

  Future<void> claimUsername({
    required String uid,
    required String rawUsername,
  }) async {
    final normalized = rawUsername.trim().toLowerCase().replaceAll('@', '');
    final valid = RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(normalized);
    if (!valid) {
      throw const FormatException(
        'Username hanya boleh huruf kecil, angka, dan underscore (3-20 karakter).',
      );
    }

    final usernameRef = _db.collection('usernames').doc(normalized);
    final userRef = _db.collection('users').doc(uid);

    await _db.runTransaction((tx) async {
      final existing = await tx.get(usernameRef);
      if (existing.exists) {
        final owner = existing.data()?['uid'];
        if (owner != uid) {
          throw StateError('Username "@$normalized" sudah digunakan.');
        }
        return;
      }

      final userSnap = await tx.get(userRef);
      final oldUsername = (userSnap.data()?['username'] as String?)?.trim().toLowerCase() ?? '';
      if (oldUsername.isNotEmpty && oldUsername != normalized) {
        final oldUsernameRef = _db.collection('usernames').doc(oldUsername);
        tx.delete(oldUsernameRef);
      }

      tx.set(usernameRef, {
        'uid': uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.set(
        userRef,
        {
          'username': normalized,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    });
  }

  Future<String> uploadChatImage({
    required String channelId,
    required File file,
  }) => MediaStorage.instance.upload(file, 'chat');

  List<String> extractMentions(String text) {
    final regex = RegExp(r'@([a-zA-Z0-9_]{3,20})');
    return regex
        .allMatches(text)
        .map((m) => m.group(1)!.toLowerCase())
        .toSet()
        .toList();
  }

  Future<void> sendMessage({
    required String channelId,
    required String senderId,
    required String senderName,
    required String senderUsername,
    String? senderAvatar,
    String? senderTitleName,
    bool isVerified = false,
    required String text,
    String? imageUrl,
    MessageReplyPreview? replyTo,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && (imageUrl == null || imageUrl.isEmpty)) return;

    final mentions = withoutNameTags(extractMentions(trimmed), trimmed);
    final me = await _db.collection('users').doc(senderId).get();
    final claimed = me.data()?['username'] as String?;
    if (claimed != null && claimed.isNotEmpty) senderUsername = claimed;
    mentions.remove(senderUsername.toLowerCase());
    final channelRef = _db.collection('community_channels').doc(channelId);
    final msgRef = channelRef.collection('messages').doc();

    final targets = <String, String>{};
    for (final name in mentions.take(5)) {
      final doc = await _db.collection('usernames').doc(name).get();
      final uid = doc.data()?['uid'] as String?;
      if (uid != null) targets[uid] = 'mention';
    }
    for (final uid in nameMentionUids(trimmed).take(5)) {
      targets[uid] = 'mention';
    }
    if (replyTo != null) {
      final src = await channelRef.collection('messages').doc(replyTo.messageId).get();
      final uid = src.data()?['senderId'] as String?;
      if (uid != null) targets[uid] = 'reply';
    }
    targets.remove(senderId);

    await _db.runTransaction((tx) async {
      for (final t in targets.entries) {
        tx.set(_db.collection('user_notifications').doc(t.key).collection('items').doc(), {
          'senderId': senderId,
          'senderName': senderName,
          'type': t.value,
          'channelId': channelId,
          'text': trimmed.length > 120 ? trimmed.substring(0, 120) : trimmed,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      tx.set(msgRef, {
        'senderId': senderId,
        'senderName': senderName,
        'senderUsername': senderUsername,
        'senderAvatar': senderAvatar,
        'senderTitleName': senderTitleName,
        'isVerified': isVerified,
        'text': trimmed,
        'imageUrl': imageUrl,
        'replyTo': replyTo?.toMap(),
        'mentions': mentions,
        'reactions': <String, List<String>>{},
        'threadId': null,
        'threadReplyCount': 0,
        'threadParticipantCount': 0,
        'isEdited': false,
        'isDeleted': false,
        'deletedBy': null,
        'deletedByUsername': null,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

      tx.update(channelRef, {
        'lastMessageText': trimmed.isNotEmpty ? trimmed : 'Gambar',
        'lastSenderName': senderName,
        'lastMessageAt': FieldValue.serverTimestamp(),
      });
    });
    unawaited(TitleService.countMessage(msgRef));
  }

  Future<void> _syncLastMessage(String channelId) async {
    final channelRef = _db.collection('community_channels').doc(channelId);
    final latestSnap = await channelRef
        .collection('messages')
        .orderBy('createdAt', descending: true)
        .limit(1)
        .get();

    if (latestSnap.docs.isEmpty) {
      await channelRef.update({
        'lastMessageText': '',
        'lastSenderName': '',
      });
      return;
    }

    final data = latestSnap.docs.first.data();
    final isDeleted = data['isDeleted'] == true;
    final text = isDeleted
        ? 'Pesan telah dihapus'
        : (data['text'] as String? ?? '');
    final senderName = data['senderName'] as String? ?? '';
    final createdAt = data['createdAt'];

    final payload = <String, dynamic>{
      'lastMessageText': text,
      'lastSenderName': senderName,
    };
    if (createdAt != null) {
      payload['lastMessageAt'] = createdAt;
    }

    await channelRef.update(payload);
  }

  Future<void> editMessage({
    required String channelId,
    required String messageId,
    required String editorId,
    required String newText,
  }) async {
    final trimmed = newText.trim();
    if (trimmed.isEmpty) return;

    final msgRef = _db
        .collection('community_channels')
        .doc(channelId)
        .collection('messages')
        .doc(messageId);
    final histRef = msgRef.collection('history').doc();

    await _db.runTransaction((tx) async {
      final snap = await tx.get(msgRef);
      if (!snap.exists) return;
      final oldText = snap.data()?['text'] as String? ?? '';

      tx.set(histRef, {
        'action': 'edit',
        'actorId': editorId,
        'previousText': oldText,
        'newText': trimmed,
        'createdAt': FieldValue.serverTimestamp(),
      });

      tx.update(msgRef, {
        'text': trimmed,
        'isEdited': true,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });

    await _syncLastMessage(channelId);
  }

  Future<void> softDeleteMessage({
    required String channelId,
    required String messageId,
    required String actorId,
    required String actorUsername,
    required bool isAdminAction,
    String? reason,
  }) async {
    final msgRef = _db
        .collection('community_channels')
        .doc(channelId)
        .collection('messages')
        .doc(messageId);
    final histRef = msgRef.collection('history').doc();

    await _db.runTransaction((tx) async {
      final snap = await tx.get(msgRef);
      if (!snap.exists) return;
      final oldData = snap.data() ?? {};

      tx.set(histRef, {
        'action': 'delete',
        'actorId': actorId,
        'previousText': oldData['text'] ?? '',
        'previousImageUrl': oldData['imageUrl'],
        'reason': reason,
        'createdAt': FieldValue.serverTimestamp(),
      });

      tx.update(msgRef, {
        'isDeleted': true,
        'deletedBy': actorId,
        'deletedByUsername': actorUsername,
        'deletedAt': FieldValue.serverTimestamp(),
        'text': '',
        'imageUrl': null,
      });

      if (isAdminAction) {
        final auditRef = _db.collection('admin_audit_logs').doc();
        tx.set(auditRef, {
          'actorId': actorId,
          'actorUsername': actorUsername,
          'action': 'delete_message',
          'targetType': 'message',
          'targetId': messageId,
          'channelId': channelId,
          'reason': reason ?? 'Pelanggaran aturan komunitas',
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    });

    await _syncLastMessage(channelId);
  }

  Future<void> toggleReaction({
    required String channelId,
    required String messageId,
    required String uid,
    required String emoji,
    String? threadId,
  }) async {
    final msgRef = _db
        .collection(threadId == null ? 'community_channels' : 'community_threads')
        .doc(threadId ?? channelId)
        .collection('messages')
        .doc(messageId);

    await _db.runTransaction((tx) async {
      final snap = await tx.get(msgRef);
      if (!snap.exists) return;
      final reactions = Map<String, dynamic>.from(
        snap.data()?['reactions'] as Map? ?? {},
      );
      final had = List<String>.from(reactions[emoji] ?? const []).contains(uid);
      // Satu pengguna hanya boleh punya satu reaction per pesan.
      for (final key in reactions.keys.toList()) {
        final users = List<String>.from(reactions[key] as List)..remove(uid);
        if (users.isEmpty) {
          reactions.remove(key);
        } else {
          reactions[key] = users;
        }
      }
      if (!had) {
        reactions[emoji] = [...List<String>.from(reactions[emoji] ?? const []), uid];
      }
      tx.update(msgRef, {'reactions': reactions});
    });
  }

  Future<void> togglePinMessage({
    required String channelId,
    required String messageId,
    required String actorId,
    required String actorUsername,
    required bool shouldPin,
  }) async {
    final channelRef = _db.collection('community_channels').doc(channelId);
    final auditRef = _db.collection('admin_audit_logs').doc();

    await _db.runTransaction((tx) async {
      tx.update(channelRef, {
        'pinnedMessageIds': shouldPin
            ? FieldValue.arrayUnion([messageId])
            : FieldValue.arrayRemove([messageId]),
      });
      tx.set(auditRef, {
        'actorId': actorId,
        'actorUsername': actorUsername,
        'action': shouldPin ? 'pin_message' : 'unpin_message',
        'targetType': 'message',
        'targetId': messageId,
        'channelId': channelId,
        'createdAt': FieldValue.serverTimestamp(),
      });
    });
  }

  /// Mute/suspend/ban. [duration] null = permanen, Duration.zero = cabut.
  /// Sanksi dan audit log ditulis dalam satu batch (diwajibkan oleh rules).
  Future<void> setSanction({
    required String targetId,
    required SanctionType type,
    required Duration? duration,
    required String reason,
    required String actorId,
    required String actorUsername,
  }) async {
    final until = duration == null
        ? DateTime.utc(9999)
        : DateTime.now().add(duration);
    final auditRef = _db.collection('admin_audit_logs').doc();
    final batch = _db.batch()
      ..set(
        _db.collection('user_sanctions').doc(targetId),
        {
          type.field: Timestamp.fromDate(
            duration == Duration.zero ? DateTime.utc(1970) : until,
          ),
          'reason': reason,
          'actorId': actorId,
          'auditId': auditRef.id,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      )
      ..set(auditRef, {
        'actorId': actorId,
        'actorUsername': actorUsername,
        'action': duration == Duration.zero ? 'un${type.name}' : type.name,
        'targetType': 'user',
        'targetId': targetId,
        'durationMinutes': duration?.inMinutes,
        'reason': reason,
        'createdAt': FieldValue.serverTimestamp(),
      });
    await batch.commit();
  }

  Future<void> reportMessage({
    required String channelId,
    required String messageId,
    required String reporterId,
    required String reason,
    String? note,
  }) async {
    await _db.collection('community_reports').add({
      'targetType': 'message',
      'channelId': channelId,
      'messageId': messageId,
      'reporterId': reporterId,
      'reason': reason,
      'note': note ?? '',
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });
  }
}
