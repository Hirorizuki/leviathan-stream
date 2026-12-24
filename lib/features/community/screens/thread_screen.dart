import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/title_service.dart';
import '../models/community_models.dart';
import '../providers/community_providers.dart';
import '../widgets/message_bubble.dart';
import '../widgets/mentions.dart';

class ThreadScreen extends ConsumerStatefulWidget {
  const ThreadScreen({super.key, required this.channelId, required this.parent, required this.canWrite});
  final bool canWrite;
  final String channelId;
  final CommunityMessage parent;

  @override
  ConsumerState<ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends ConsumerState<ThreadScreen> {
  final _text = TextEditingController();
  final _db = FirebaseFirestore.instance;
  late final _thread = _db.collection('community_threads').doc(widget.parent.id);
  late final _stream = _thread
      .collection('messages')
      .orderBy('createdAt', descending: true)
      .limit(100)
      .snapshots();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final user = FirebaseAuth.instance.currentUser;
    final body = _text.text.trim();
    if (user == null || body.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    _text.clear();
    try {
      final profile = (await _db.collection('users').doc(user.uid).get()).data();
      if (!(await _thread.get()).exists) {
        await _thread.set({
          'channelId': widget.channelId,
          'parentMessageId': widget.parent.id,
          'title': widget.parent.text,
          'creatorId': user.uid,
          'status': 'active',
          'replyCount': 0,
          'participantIds': <String>[],
        });
      }
      final mentioned = <String>{};
      mentioned.addAll(
        nameMentionUids(body).where((id) => id != user.uid).take(5),
      );
      final names = withoutNameTags(
        ref.read(communityRepositoryProvider).extractMentions(body),
        body,
      );
      for (final name in names.take(5)) {
        final id = (await _db.collection('usernames').doc(name).get()).data()?['uid'] as String?;
        if (id != null && id != user.uid) mentioned.add(id);
      }
      final msgRef = _thread.collection('messages').doc();
      final batch = _db.batch()
        ..set(msgRef, {
          'senderId': user.uid,
          'senderName': user.displayName ?? 'User',
          'senderUsername': profile?['username'] ?? 'user',
          'senderAvatar': user.photoURL,
          'text': body,
          'reactions': <String, dynamic>{},
          'isDeleted': false,
          'createdAt': FieldValue.serverTimestamp(),
        })
        ..update(_thread, {
          'replyCount': FieldValue.increment(1),
          'participantIds': FieldValue.arrayUnion([user.uid]),
          'lastActivityAt': FieldValue.serverTimestamp(),
        })
        ..update(
          _db.collection('community_channels').doc(widget.channelId)
              .collection('messages').doc(widget.parent.id),
          {'threadReplyCount': FieldValue.increment(1)},
        );
      for (final id in mentioned) {
        batch.set(_db.collection('user_notifications').doc(id).collection('items').doc(), {
          'senderId': user.uid,
          'senderName': user.displayName ?? 'User',
          'type': 'mention',
          'channelId': widget.channelId,
          'text': body.length > 120 ? body.substring(0, 120) : body,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      unawaited(TitleService.countMessage(msgRef));
    } catch (e) {
      _text.text = body;
      messenger.showSnackBar(SnackBar(content: Text('Gagal mengirim: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Thread')),
      body: SafeArea(
        child: Column(children: [
          ListTile(
            title: Text('@${widget.parent.senderUsername}'),
            subtitle: Text(widget.parent.text, maxLines: 3),
          ),
          const Divider(height: 1),
          Expanded(
            child: StreamBuilder(
              stream: _stream,
              builder: (context, snap) {
                if (snap.hasError) return Center(child: Text('${snap.error}'));
                final docs = snap.data?.docs ?? [];
                return ListView.builder(
                  reverse: true,
                  itemCount: docs.length,
                  itemBuilder: (_, i) {
                    final m = CommunityMessage.fromDoc(docs[i]);
                    return MessageBubble(
                      message: m,
                      currentUserId: uid,
                      onDelete: m.senderId != uid
                          ? null
                          : () => docs[i].reference.update(
                              {'isDeleted': true, 'text': '', 'deletedBy': uid}),
                      onReact: (emoji) =>
                          ref.read(communityRepositoryProvider).toggleReaction(
                                channelId: widget.channelId,
                                threadId: widget.parent.id,
                                messageId: m.id,
                                uid: uid,
                                emoji: emoji,
                              ),
                    );
                  },
                );
              },
            ),
          ),
          if (widget.canWrite) MentionSuggestions(controller: _text, channelId: widget.channelId),
          if (widget.canWrite) Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              controller: _text,
              maxLength: 2000,
              decoration: InputDecoration(
                hintText: 'Balas di Thread...',
                counterText: '',
                suffixIcon:
                    IconButton(onPressed: _send, icon: const Icon(Icons.send)),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
