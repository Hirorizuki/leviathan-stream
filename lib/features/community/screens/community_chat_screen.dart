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
import '../widgets/pinned_banner.dart';
import '../widgets/channel_presence.dart';
import '../widgets/unread_badge.dart';

class CommunityChatScreen extends ConsumerStatefulWidget {
  final CommunityChannel channel;
  const CommunityChatScreen({super.key, required this.channel});

  @override
  ConsumerState<CommunityChatScreen> createState() =>
      _CommunityChatScreenState();
}

class _CommunityChatScreenState extends ConsumerState<CommunityChatScreen> {
  final _textCtrl = TextEditingController();
  final _keys = <String, GlobalKey>{};
  String? _pendingJump;
  String? _highlight;

  void _resolveJump(List<CommunityMessage> messages) {
    final id = _pendingJump;
    if (id == null || !mounted) return;
    final target = _keys[id]?.currentContext;
    if (target != null && messages.any((m) => m.id == id)) {
      _pendingJump = null;
      Scrollable.ensureVisible(target,
          alignment: 0.5, duration: const Duration(milliseconds: 350));
      setState(() => _highlight = id);
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _highlight = null);
      });
    } else if (messages.length >= _limit) {
      setState(() => _limit += 100);
    } else {
      _pendingJump = null;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Pesan tidak ditemukan')));
    }
  }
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
      maxHeight: 1280,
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
    final channel = ref
            .watch(communityChannelsProvider)
            .valueOrNull
            ?.cast<CommunityChannel?>()
            .firstWhere((c) => c?.id == widget.channel.id, orElse: () => null) ??
        widget.channel;
    final canWrite = !channel.isLocked &&
        (channel.writeRole != 'admin' || role.isAdmin);
    final canPin = role.hasPermission('pin_message');
    final canDeleteAsAdmin = role.hasPermission('delete_message');

    final msgsAsync = ref.watch(
      channelMessagesProvider((channelId: channel.id, limit: _limit)),
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(channel.name, style: const TextStyle(fontSize: 16)),
            ChannelPresence(channelId: channel.id),
          ],
        ),
      ),
      body: Column(
        children: [
          if (channel.pinnedMessageIds.isNotEmpty)
            PinnedBanner(
              channelId: channel.id,
              ids: channel.pinnedMessageIds,
              onTap: (id) => setState(() => _pendingJump = id),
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
                // Pesan yang tampil dianggap sudah dibaca.
                final times = messages.map((m) => m.createdAt).whereType<DateTime>();
                if (times.isNotEmpty) {
                  ChannelRead.mark(
                    channel.id,
                    times.reduce((a, b) => a.isAfter(b) ? a : b),
                  );
                }
                if (_pendingJump != null) {
                  WidgetsBinding.instance
                      .addPostFrameCallback((_) => _resolveJump(messages));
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
                  child: SingleChildScrollView(
                    reverse: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = messages.length - 1; i >= 0; i--)
                          Builder(
                            key: _keys.putIfAbsent(messages[i].id, () => GlobalKey()),
                            builder: (ctx) {
                      final m = messages[i];
                      final repo = ref.read(communityRepositoryProvider);
                      final isPinned =
                          channel.pinnedMessageIds.contains(m.id);

                      final bubble = MessageBubble(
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
                                  channelId: channel.id,
                                  messageId: m.id,
                                  actorId: currentUid,
                                  actorUsername:
                                      (user?.email ?? 'admin').split('@').first,
                                  shouldPin: !isPinned,
                                )
                            : null,
                        onDelete: () => repo.softDeleteMessage(
                          channelId: channel.id,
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
                        onReplyTap: m.replyTo == null
                            ? null
                            : () => setState(
                                () => _pendingJump = m.replyTo!.messageId),
                        onThread: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ThreadScreen(
                                channelId: channel.id,
                                parent: m,
                                canWrite: canWrite))),
                        onReport: () => repo.reportMessage(
                          channelId: channel.id,
                          messageId: m.id,
                          reporterId: currentUid,
                          reason: 'Pelanggaran aturan komunitas',
                        ),
                        onReact: (emoji) {
                          final messenger = ScaffoldMessenger.of(context);
                          repo
                              .toggleReaction(
                                channelId: channel.id,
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
                      return ColoredBox(
                        color: _highlight == m.id ? Colors.white12 : Colors.transparent,
                        child: bubble,
                      );
                            },
                          ),
                      ],
                    ),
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
          if (canWrite) MentionSuggestions(controller: _textCtrl, channelId: widget.channel.id),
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
                        hintText: channel.isLocked
                            ? 'Ruang chat dikunci'
                            : (channel.writeRole == 'admin' &&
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
