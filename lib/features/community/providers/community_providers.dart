import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/community_repository.dart';
import '../models/community_models.dart';

final communityRepositoryProvider = Provider<CommunityRepository>((ref) {
  return CommunityRepository();
});

final communityChannelsProvider = StreamProvider.autoDispose<List<CommunityChannel>>((ref) {
  ref.watch(authUidProvider);
  return ref.watch(communityRepositoryProvider).watchChannels();
});

final channelMessagesProvider = StreamProvider.autoDispose.family<List<CommunityMessage>,
    ({String channelId, int limit})>(
  (ref, arg) {
    return ref
        .watch(communityRepositoryProvider)
        .watchMessages(arg.channelId, limit: arg.limit);
  },
);

final userRoleProvider = StreamProvider.autoDispose.family<UserRoleInfo, String>(
  (ref, uid) {
    return ref.watch(communityRepositoryProvider).watchUserRole(uid);
  },
);

final authUidProvider = StreamProvider<String?>(
    (ref) => FirebaseAuth.instance.authStateChanges().map((u) => u?.uid));
