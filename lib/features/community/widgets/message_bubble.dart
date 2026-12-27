import 'package:flutter/material.dart';
import 'mentions.dart';
import 'titles.dart';
import '../providers/community_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/community_models.dart';

class MessageBubble extends ConsumerWidget {
  final CommunityMessage message;
  final String currentUserId;
  final bool canDeleteAsAdmin;
  final bool canPin;
  final bool isPinned;
  final VoidCallback? onReply;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onReport;
  final VoidCallback? onPin;
  final VoidCallback? onModerate;
  final VoidCallback? onThread;
  final VoidCallback? onReplyTap;
  final ValueChanged<String>? onReact;

  const MessageBubble({
    super.key,
    required this.message,
    required this.currentUserId,
    this.canDeleteAsAdmin = false,
    this.canPin = false,
    this.isPinned = false,
    this.onReply,
    this.onEdit,
    this.onDelete,
    this.onReport,
    this.onPin,
    this.onModerate,
    this.onThread,
    this.onReplyTap,
    this.onReact,
  });

  String _formatTime(DateTime? dt) {
    if (dt == null) return '';
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  void _openImageViewer(BuildContext context, String url) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black),
          body: Center(
            child: InteractiveViewer(
              child: Image.network(url),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final senderRole = ref.watch(userRoleProvider(message.senderId)).valueOrNull;
    final equipped = List<String>.from(
        ref.watch(userStatsProvider(message.senderId)).valueOrNull?['equipped'] ??
            const []);
    final isMe = message.senderId == currentUserId;
    final align = isMe ? Alignment.centerRight : Alignment.centerLeft;
    final bubbleColor = isMe
        ? const Color(0xFF5865F2).withOpacity(0.28)
        : const Color(0xFF1A1A26);

    final deletedText = message.deletedBy == currentUserId
        ? 'Anda menghapus pesan ini.'
        : '@${message.deletedByUsername ?? message.senderUsername} telah menghapus pesan ini.';

    return Align(
      alignment: align,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isMe)
            Padding(
              padding: const EdgeInsets.only(left: 8, top: 4),
              child: CircleAvatar(
                radius: 17,
                backgroundImage: (message.senderAvatar ?? '').isNotEmpty
                    ? NetworkImage(message.senderAvatar!)
                    : null,
                child: (message.senderAvatar ?? '').isEmpty
                    ? Text(message.senderName.isEmpty
                        ? '?'
                        : message.senderName.characters.first.toUpperCase())
                    : null,
              ),
            ),
          Flexible(child: GestureDetector(
        onLongPress: () => _showActionsSheet(context, isMe),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          constraints: BoxConstraints(
            minWidth: isMe ? 110 : 190,
            maxWidth: MediaQuery.of(context).size.width * 0.78,
          ),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(14),
              topRight: const Radius.circular(14),
              bottomLeft: Radius.circular(isMe ? 14 : 4),
              bottomRight: Radius.circular(isMe ? 4 : 14),
            ),
          ),
          child: Column(
            crossAxisAlignment:
                isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (!isMe && !message.isDeleted)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        message.senderName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: Color(0xFF9B5CFF),
                        ),
                      ),
                      if (senderRole?.isAdmin ?? false)
                        const Icon(Icons.verified, size: 14, color: Colors.blueAccent),
                      if (senderRole?.isSuperAdmin ?? false)
                        TitleBadge.superAdmin
                      else if (senderRole?.isAdmin ?? false)
                        TitleBadge.admin,
                      for (final t in titles)
                        if (equipped.contains(t.id)) TitleBadge.of(t),
                    ],
                  ),
                      Text('@${message.senderUsername}',
                          style: const TextStyle(fontSize: 11, color: Colors.white54)),
                    ],
                  ),
                ),
              if (message.replyTo != null && !message.isDeleted)
                GestureDetector(onTap: onReplyTap, child: Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(8),
                    border: const Border(
                      left: BorderSide(color: Color(0xFF9B5CFF), width: 3),
                    ),
                  ),
                  child: Text(
                    '${message.replyTo!.senderName}: ${message.replyTo!.text}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                )),
              if (message.isDeleted)
                Text(
                  deletedText,
                  style: const TextStyle(
                    fontStyle: FontStyle.italic,
                    color: Colors.white54,
                    fontSize: 13,
                  ),
                )
              else ...[
                if (message.imageUrl != null && message.imageUrl!.isNotEmpty)
                  GestureDetector(
                    onTap: () => _openImageViewer(context, message.imageUrl!),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.network(
                          message.imageUrl!,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                if (message.text.isNotEmpty)
                  mentionText(context, message.text, self: message.senderUsername),
              ],
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isPinned && !message.isDeleted)
                    const Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: Icon(
                        Icons.push_pin_rounded,
                        size: 11,
                        color: Colors.amberAccent,
                      ),
                    ),
                  if (message.isEdited && !message.isDeleted)
                    const Text(
                      'Diedit · ',
                      style: TextStyle(fontSize: 10, color: Colors.white54),
                    ),
                  Text(
                    _formatTime(message.createdAt),
                    style: const TextStyle(fontSize: 10, color: Colors.white54),
                  ),
                ],
              ),
              if (message.reactions.isNotEmpty && !message.isDeleted)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: message.reactions.entries.map((entry) {
                      final active = entry.value.contains(currentUserId);
                      return InkWell(
                        onTap: () => onReact?.call(entry.key),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: active
                                ? const Color(0xFF9B5CFF).withOpacity(0.35)
                                : Colors.black26,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${entry.key} ${entry.value.length}',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
            ],
          ),
        ),
      )),
        ],
      ),
    );
  }

  void _showActionsSheet(BuildContext context, bool isMe) {
    if (message.isDeleted) return;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: ['👍', '❤️', '😂', '🔥', '👎'].map((emoji) {
                  return InkWell(
                    onTap: () {
                      Navigator.pop(ctx);
                      onReact?.call(emoji);
                    },
                    child: Text(emoji, style: const TextStyle(fontSize: 24)),
                  );
                }).toList(),
              ),
            ),
            const Divider(height: 1),
            if (onReply != null)
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Balas'),
                onTap: () {
                  Navigator.pop(ctx);
                  onReply?.call();
                },
              ),
            if (isMe && onEdit != null)
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Edit'),
                onTap: () {
                  Navigator.pop(ctx);
                  onEdit?.call();
                },
              ),
            if (canPin && onPin != null)
              ListTile(
                leading: const Icon(Icons.push_pin_rounded),
                title: Text(isPinned ? 'Lepas Pin' : 'Pin Pesan'),
                onTap: () {
                  Navigator.pop(ctx);
                  onPin?.call();
                },
              ),
            if ((isMe || canDeleteAsAdmin) && onDelete != null)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('Hapus'),
                onTap: () {
                  Navigator.pop(ctx);
                  onDelete?.call();
                },
              ),
            if (onThread != null)
              ListTile(
                leading: const Icon(Icons.account_tree_outlined),
                title: Text(message.threadReplyCount > 0
                    ? 'Buka Thread (${message.threadReplyCount} balasan)'
                    : 'Buat Thread'),
                onTap: () {
                  Navigator.pop(ctx);
                  onThread?.call();
                },
              ),
            if (!isMe && onModerate != null)
              ListTile(
                leading: const Icon(Icons.gavel),
                title: const Text('Moderasi pengguna'),
                onTap: () {
                  Navigator.pop(ctx);
                  onModerate?.call();
                },
              ),
            if (!isMe && onReport != null)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Laporkan'),
                onTap: () {
                  Navigator.pop(ctx);
                  onReport?.call();
                },
              ),
          ],
        ),
      ),
    );
  }
}
