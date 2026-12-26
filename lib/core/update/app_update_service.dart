import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'app_update_models.dart';
import 'app_update_repository.dart';

class AppUpdateException implements Exception {
  const AppUpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}

class AppUpdateService {
  AppUpdateService({
    AppUpdateRepository? repository,
    Dio? dio,
    String? releaseChannel,
  })  : _repository = repository ?? AppUpdateRepository(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 20),
                receiveTimeout: const Duration(minutes: 5),
                followRedirects: true,
                maxRedirects: 5,
              ),
            ),
        releaseChannel = releaseChannel ??
            const String.fromEnvironment(
              'RELEASE_CHANNEL',
              defaultValue: 'public',
            );

  final AppUpdateRepository _repository;
  final Dio _dio;
  final String releaseChannel;

  Future<PackageInfo> getPackageInfo() => PackageInfo.fromPlatform();

  Future<AppUpdateCheckResult> checkForUpdate() async {
    final info = await getPackageInfo();
    final currentBuild = int.tryParse(info.buildNumber) ?? 0;
    final remote = await _repository.fetchLatestRelease(channel: releaseChannel);

    if (remote == null || remote.buildNumber <= currentBuild) {
      return AppUpdateCheckResult(
        status: AppUpdateStatus.upToDate,
        currentVersionName: info.version,
        currentBuildNumber: currentBuild,
        channel: releaseChannel,
        release: remote,
      );
    }

    final isForced = remote.forceUpdate ||
        (remote.minSupportedBuildNumber > 0 &&
            currentBuild < remote.minSupportedBuildNumber);

    return AppUpdateCheckResult(
      status: isForced
          ? AppUpdateStatus.forceUpdate
          : AppUpdateStatus.optionalUpdate,
      currentVersionName: info.version,
      currentBuildNumber: currentBuild,
      channel: releaseChannel,
      release: remote,
    );
  }

  Future<File> downloadAndVerifyApk({
    required AppReleaseInfo release,
    required CancelToken cancelToken,
    required void Function(double progress, int received, int total) onProgress,
  }) async {
    final tempDir = await getTemporaryDirectory();
    final updatesDir = Directory('${tempDir.path}/updates');
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    // Bersihkan file APK lama agar cache tidak membengkak.
    await for (final entity in updatesDir.list()) {
      if (entity is File && entity.path.endsWith('.apk')) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }

    final targetFile = File(
      '${updatesDir.path}/leviathan-${release.channel}-${release.buildNumber}.apk',
    );

    await _dio.download(
      release.apkUrl,
      targetFile.path,
      cancelToken: cancelToken,
      deleteOnError: true,
      onReceiveProgress: (received, total) {
        final effectiveTotal = total > 0 ? total : release.fileSizeBytes;
        final progress =
            effectiveTotal > 0 ? (received / effectiveTotal).clamp(0.0, 1.0) : 0.0;
        onProgress(progress, received, effectiveTotal);
      },
    );

    if (!await targetFile.exists()) {
      throw const AppUpdateException('File APK tidak ditemukan setelah unduhan.');
    }

    final fileSize = await targetFile.length();
    if (fileSize <= 0) {
      await _safeDelete(targetFile);
      throw const AppUpdateException('Ukuran file APK tidak valid (0 byte).');
    }

    if (release.fileSizeBytes > 0 && fileSize != release.fileSizeBytes) {
      await _safeDelete(targetFile);
      throw AppUpdateException(
        'Ukuran file tidak cocok ($fileSize != ${release.fileSizeBytes} byte).',
      );
    }

    final digest = await sha256.bind(targetFile.openRead()).first;
    final actualSha = digest.toString().toLowerCase();
    if (actualSha != release.sha256.toLowerCase()) {
      await _safeDelete(targetFile);
      throw const AppUpdateException(
        'Verifikasi SHA-256 gagal. File unduhan kemungkinan korup.',
      );
    }

    return targetFile;
  }

  Future<OpenResult> openInstaller(File apkFile) async {
    return OpenFilex.open(
      apkFile.path,
      type: 'application/vnd.android.package-archive',
    );
  }

  Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
