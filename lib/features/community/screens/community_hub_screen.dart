import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/community_providers.dart';
import 'community_chat_screen.dart';

class CommunityHubScreen extends ConsumerWidget {
  const CommunityHubScreen({super.key});

  IconData _iconForType(String type) {
    switch (type) {
      case 'anime':
        return Icons.live_tv_rounded;
      case 'donghua':
        return Icons.auto_awesome_rounded;
      case 'announcement':
        return Icons.campaign_rounded;
      default:
        return Icons.forum_rounded;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channelsAsync = ref.watch(communityChannelsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Komunitas Leviathan'),
        centerTitle: false,
      ),
      body: channelsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Text('Gagal memuat kategori: $err'),
        ),
        data: (channels) {
          if (channels.isEmpty) {
            return const Center(
              child: Text('Belum ada ruang chat tersedia.'),
            );
          }

          return ListView.separated(
            itemCount: channels.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final ch = channels[index];
              return ListTile(
                leading: CircleAvatar(
                  child: Icon(_iconForType(ch.type)),
                ),
                title: Row(
                  children: [
                    Text(
                      ch.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (ch.writeRole == 'admin') ...[
                      const SizedBox(width: 6),
                      const Icon(Icons.verified_user_rounded, size: 15),
                    ],
                  ],
                ),
                subtitle: Text(
                  ch.lastMessageText.isNotEmpty
                      ? '${ch.lastSenderName}: ${ch.lastMessageText}'
                      : ch.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: ch.isLocked
                    ? const Icon(Icons.lock_rounded, size: 18)
                    : const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CommunityChatScreen(channel: ch),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
