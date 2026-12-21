import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import '../models/community_models.dart';

class CommunityRepository {
  CommunityRepository({
    FirebaseFirestore? firestore,
    FirebaseStorage? storage,
  })  : _db = firestore ?? FirebaseFirestore.instance,
        _storage = storage ?? FirebaseStorage.instance;

  final FirebaseFirestore _db;
  final FirebaseStorage _storage;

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
      tx.set(usernameRef, {
        'uid': uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.set(userRef, {'username': normalized}, SetOptions(merge: true));
    });
  }

  Future<String> uploadChatImage({
    required String channelId,
    required File file,
  }) async {
    final bytes = await file.length();
    if (bytes > maxImageBytes) {
      throw Exception('Ukuran gambar melebihi batas maksimal 5 MB.');
    }
    final ext = file.path.split('.').last.toLowerCase();
    const allowed = {'jpg', 'jpeg', 'png', 'webp'};
    if (!allowed.contains(ext)) {
      throw Exception('Format gambar harus JPG, PNG, atau WEBP.');
    }
    final contentType = ext == 'png'
        ? 'image/png'
        : (ext == 'webp' ? 'image/webp' : 'image/jpeg');

    final fileName = '${DateTime.now().millisecondsSinceEpoch}.$ext';
    final ref = _storage.ref('community/$channelId/$fileName');
    await ref.putFile(file, SettableMetadata(contentType: contentType));
    return ref.getDownloadURL();
  }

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

    final mentions = extractMentions(trimmed);
    final channelRef = _db.collection('community_channels').doc(channelId);
    final msgRef = channelRef.collection('messages').doc();

    await _db.runTransaction((tx) async {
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
  }

  Future<void> toggleReaction({
    required String channelId,
    required String messageId,
    required String uid,
    required String emoji,
  }) async {
    final msgRef = _db
        .collection('community_channels')
        .doc(channelId)
        .collection('messages')
        .doc(messageId);

    await _db.runTransaction((tx) async {
      final snap = await tx.get(msgRef);
      if (!snap.exists) return;
      final reactions = Map<String, dynamic>.from(
        snap.data()?['reactions'] as Map? ?? {},
      );
      final current = List<String>.from(reactions[emoji] ?? const []);
      if (current.contains(uid)) {
        current.remove(uid);
      } else {
        current.add(uid);
      }
      if (current.isEmpty) {
        reactions.remove(emoji);
      } else {
        reactions[emoji] = current;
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
