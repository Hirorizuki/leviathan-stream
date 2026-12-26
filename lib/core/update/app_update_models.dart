import 'package:cloud_firestore/cloud_firestore.dart';

enum AppUpdateStatus {
  upToDate,
  optionalUpdate,
  forceUpdate,
}

class AppReleaseInfo {
  const AppReleaseInfo({
    required this.versionName,
    required this.buildNumber,
    required this.minSupportedBuildNumber,
    required this.channel,
    required this.apkUrl,
    required this.sha256,
    required this.fileSizeBytes,
    required this.changelog,
    required this.forceUpdate,
    this.publishedAt,
  });

  final String versionName;
  final int buildNumber;
  final int minSupportedBuildNumber;
  final String channel;
  final String apkUrl;
  final String sha256;
  final int fileSizeBytes;
  final String changelog;
  final bool forceUpdate;
  final DateTime? publishedAt;

  factory AppReleaseInfo.fromMap(Map<String, dynamic> map) {
    DateTime? parsedDate;
    final rawDate = map['publishedAt'];
    if (rawDate is Timestamp) {
      parsedDate = rawDate.toDate();
    } else if (rawDate is String) {
      parsedDate = DateTime.tryParse(rawDate);
    }

    return AppReleaseInfo(
      versionName: (map['versionName'] as String? ?? '').trim(),
      buildNumber: (map['buildNumber'] as num? ?? 0).toInt(),
      minSupportedBuildNumber:
          (map['minSupportedBuildNumber'] as num? ?? 0).toInt(),
      channel: (map['channel'] as String? ?? 'public').trim().toLowerCase(),
      apkUrl: (map['apkUrl'] as String? ?? '').trim(),
      sha256: (map['sha256'] as String? ?? '').trim().toLowerCase(),
      fileSizeBytes: (map['fileSizeBytes'] as num? ?? 0).toInt(),
      changelog: (map['changelog'] as String? ?? '').trim(),
      forceUpdate: map['forceUpdate'] == true,
      publishedAt: parsedDate,
    );
  }

  bool get isValid =>
      versionName.isNotEmpty &&
      buildNumber > 0 &&
      apkUrl.startsWith('https://') &&
      sha256.length == 64;
}

class AppUpdateCheckResult {
  const AppUpdateCheckResult({
    required this.status,
    required this.currentVersionName,
    required this.currentBuildNumber,
    required this.channel,
    this.release,
  });

  final AppUpdateStatus status;
  final String currentVersionName;
  final int currentBuildNumber;
  final String channel;
  final AppReleaseInfo? release;

  bool get hasUpdate =>
      status == AppUpdateStatus.optionalUpdate ||
      status == AppUpdateStatus.forceUpdate;
  bool get isForced => status == AppUpdateStatus.forceUpdate;
}
