import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/community_repository.dart';
import '../models/community_models.dart';

final communityRepositoryProvider = Provider<CommunityRepository>((ref) {
  return CommunityRepository();
});

final communityChannelsProvider = StreamProvider<List<CommunityChannel>>((ref) {
  return ref.watch(communityRepositoryProvider).watchChannels();
});

final channelMessagesProvider = StreamProvider.family<List<CommunityMessage>,
    ({String channelId, int limit})>(
  (ref, arg) {
    return ref
        .watch(communityRepositoryProvider)
        .watchMessages(arg.channelId, limit: arg.limit);
  },
);

final userRoleProvider = StreamProvider.family<UserRoleInfo, String>(
  (ref, uid) {
    return ref.watch(communityRepositoryProvider).watchUserRole(uid);
  },
);
