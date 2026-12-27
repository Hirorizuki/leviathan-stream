import 'package:cloud_firestore/cloud_firestore.dart';

import 'app_update_models.dart';

class AppUpdateRepository {
  AppUpdateRepository({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  String docIdForChannel(String channel) {
    final normalized = channel.trim().toLowerCase();
    return normalized == 'beta'
        ? 'latest_release_beta'
        : 'latest_release_public';
  }

  Future<AppReleaseInfo?> fetchLatestRelease({required String channel}) async {
    final docId = docIdForChannel(channel);
    final snapshot = await _firestore.collection('app_config').doc(docId).get();
    if (!snapshot.exists || snapshot.data() == null) {
      return null;
    }
    final info = AppReleaseInfo.fromMap(snapshot.data()!);
    return info.isValid ? info : null;
  }
}
