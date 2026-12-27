import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_update_models.dart';
import 'app_update_service.dart';

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  return AppUpdateService();
});

final appUpdateCheckProvider =
    FutureProvider.autoDispose<AppUpdateCheckResult>((ref) async {
  final service = ref.watch(appUpdateServiceProvider);
  return service.checkForUpdate();
});
