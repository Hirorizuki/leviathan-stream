import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../models/community_models.dart';
import '../providers/community_providers.dart';
import '../widgets/message_bubble.dart';
import '../widgets/moderation_sheet.dart';
import 'thread_screen.dart';
import '../widgets/mentions.dart';

class CommunityChatScreen extends ConsumerStatefulWidget {
  final CommunityChannel channel;
  const CommunityChatScreen({super.key, required this.channel});

  @override
  ConsumerState<CommunityChatScreen> createState() =>
      _CommunityChatScreenState();
}

class _CommunityChatScreenState extends ConsumerState<CommunityChatScreen> {
  final _textCtrl = TextEditingController();
  final _picker = ImagePicker();
  int _limit = 30;
  MessageReplyPreview? _replyingTo;
  CommunityMessage? _editingMessage;
  File? _pendingImage;
  bool _isSending = false;

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 75,
      maxWidth: 1280,
    );
    if (picked == null) return;
    setState(() => _pendingImage = File(picked.path));
  }

  Future<void> _submit() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _isSending) return;

    final repo = ref.read(communityRepositoryProvider);
    final text = _textCtrl.text.trim();
    if (text.isEmpty && _pendingImage == null) return;

    setState(() => _isSending = true);
    try {
      if (_editingMessage != null) {
        await repo.editMessage(
          channelId: widget.channel.id,
          messageId: _editingMessage!.id,
          editorId: user.uid,
          newText: text,
        );
        _editingMessage = null;
      } else {
        String? uploadedUrl;
        if (_pendingImage != null) {
          uploadedUrl = await repo.uploadChatImage(
            channelId: widget.channel.id,
            file: _pendingImage!,
          );
        }
        await repo.sendMessage(
          channelId: widget.channel.id,
          senderId: user.uid,
          senderName: user.displayName ?? 'Member',
          senderUsername: (user.email ?? 'user').split('@').first,
          senderAvatar: user.photoURL,
          text: text,
          imageUrl: uploadedUrl,
          replyTo: _replyingTo,
        );
        _replyingTo = null;
        _pendingImage = null;
      }
      _textCtrl.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal mengirim: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    final currentUid = user?.uid ?? '';
    final role = ref.watch(userRoleProvider(currentUid)).valueOrNull ??
        const UserRoleInfo();
    final canWrite = !widget.channel.isLocked &&
        (widget.channel.writeRole != 'admin' || role.isAdmin);
    final canPin = role.hasPermission('pin_message');
    final canDeleteAsAdmin = role.hasPermission('delete_message');

    final msgsAsync = ref.watch(
      channelMessagesProvider((channelId: widget.channel.id, limit: _limit)),
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.channel.name, style: const TextStyle(fontSize: 16)),
            Text(
              widget.channel.description,
              style: const TextStyle(fontSize: 11, color: Colors.white60),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          if (widget.channel.pinnedMessageIds.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: Colors.white10,
              child: Text(
                '📌 ${widget.channel.pinnedMessageIds.length} pesan disematkan',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          Expanded(
            child: msgsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) =>
                  Center(child: Text('Error memuat pesan: $err')),
              data: (messages) {
                if (messages.isEmpty) {
                  return const Center(
                    child: Text('Belum ada pesan. Mulai diskusi!'),
                  );
                }
                return NotificationListener<ScrollNotification>(
                  onNotification: (notif) {
                    if (notif.metrics.pixels >=
                        notif.metrics.maxScrollExtent - 100) {
                      if (messages.length >= _limit) {
                        setState(() => _limit += 30);
                      }
                    }
                    return false;
                  },
                  child: ListView.builder(
                    reverse: true,
                    itemCount: messages.length,
                    itemBuilder: (ctx, i) {
                      final m = messages[i];
                      final repo = ref.read(communityRepositoryProvider);
                      final isPinned =
                          widget.channel.pinnedMessageIds.contains(m.id);

                      return MessageBubble(
                        message: m,
                        currentUserId: currentUid,
                        canPin: canPin,
                        canDeleteAsAdmin: canDeleteAsAdmin,
                        isPinned: isPinned,
                        onReply: canWrite
                            ? () => setState(() {
                                  _editingMessage = null;
                                  _replyingTo = MessageReplyPreview(
                                    messageId: m.id,
                                    senderName: m.senderUsername,
                                    text: m.text.isNotEmpty
                                        ? m.text
                                        : 'Gambar',
                                    imageUrl: m.imageUrl,
                                  );
                                })
                            : null,
                        onEdit: canWrite
                            ? () => setState(() {
                                  _replyingTo = null;
                                  _pendingImage = null;
                                  _editingMessage = m;
                                  _textCtrl.text = m.text;
                                })
                            : null,
                        onPin: canPin
                            ? () => repo.togglePinMessage(
                                  channelId: widget.channel.id,
                                  messageId: m.id,
                                  actorId: currentUid,
                                  actorUsername:
                                      (user?.email ?? 'admin').split('@').first,
                                  shouldPin: !isPinned,
                                )
                            : null,
                        onDelete: () => repo.softDeleteMessage(
                          channelId: widget.channel.id,
                          messageId: m.id,
                          actorId: currentUid,
                          actorUsername:
                              (user?.email ?? 'user').split('@').first,
                          isAdminAction: m.senderId != currentUid,
                        ),
                        onModerate: SanctionType.values
                                .any((t) => role.hasPermission(t.permission))
                            ? () => showModerationSheet(
                                  context,
                                  repo: repo,
                                  role: role,
                                  targetId: m.senderId,
                                  targetName: m.senderUsername,
                                  actorId: currentUid,
                                  actorUsername:
                                      (user?.email ?? 'admin').split('@').first,
                                )
                            : null,
                        onThread: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ThreadScreen(
                                channelId: widget.channel.id, parent: m))),
                        onReport: () => repo.reportMessage(
                          channelId: widget.channel.id,
                          messageId: m.id,
                          reporterId: currentUid,
                          reason: 'Pelanggaran aturan komunitas',
                        ),
                        onReact: (emoji) {
                          final messenger = ScaffoldMessenger.of(context);
                          repo
                              .toggleReaction(
                                channelId: widget.channel.id,
                                messageId: m.id,
                                uid: currentUid,
                                emoji: emoji,
                              )
                              .catchError((Object e) {
                            messenger.showSnackBar(
                                SnackBar(content: Text('React gagal: $e')));
                          });
                        },
                      );
                    },
                  ),
                );
              },
            ),
          ),
          if (_pendingImage != null)
            Container(
              padding: const EdgeInsets.all(8),
              color: Colors.white10,
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      _pendingImage!,
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Gambar siap dikirim',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() => _pendingImage = null),
                  ),
                ],
              ),
            ),
          if (canWrite) MentionSuggestions(controller: _textCtrl),
          if (_replyingTo != null || _editingMessage != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: Colors.white10,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _editingMessage != null
                          ? 'Mengedit pesan...'
                          : 'Membalas @${_replyingTo!.senderName}: ${_replyingTo!.text}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() {
                      _replyingTo = null;
                      _editingMessage = null;
                      _textCtrl.clear();
                    }),
                  ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: Row(
                children: [
                  IconButton(
                    onPressed: canWrite ? _pickImage : null,
                    icon: const Icon(Icons.image_outlined),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _textCtrl,
                      minLines: 1,
                      maxLines: 4,
                      enabled: canWrite,
                      decoration: InputDecoration(
                        hintText: widget.channel.isLocked
                            ? 'Ruang chat dikunci'
                            : (widget.channel.writeRole == 'admin' &&
                                    !role.isAdmin
                                ? 'Hanya admin yang dapat mengirim pesan'
                                : 'Ketik pesan...'),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    onPressed: canWrite && !_isSending ? _submit : null,
                    icon: _isSending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            _editingMessage != null
                                ? Icons.check
                                : Icons.send_rounded,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
