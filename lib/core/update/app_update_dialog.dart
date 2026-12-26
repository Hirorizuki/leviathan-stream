import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';

import '../theme/leviathan_colors.dart';
import 'app_update_models.dart';
import 'app_update_service.dart';

class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.result,
    required this.service,
  });

  final AppUpdateCheckResult result;
  final AppUpdateService service;

  static Future<void> showIfNeeded(
    BuildContext context, {
    required AppUpdateCheckResult result,
    required AppUpdateService service,
  }) async {
    if (!result.hasUpdate || result.release == null) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: !result.isForced,
      builder: (_) => AppUpdateDialog(result: result, service: service),
    );
  }

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

enum _DownloadPhase { idle, downloading, verifying, ready, error }

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  _DownloadPhase _phase = _DownloadPhase.idle;
  double _progress = 0;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _errorMessage;
  CancelToken? _cancelToken;
  File? _downloadedApk;

  AppReleaseInfo get _release => widget.result.release!;

  @override
  void dispose() {
    _cancelToken?.cancel('dialog_closed');
    super.dispose();
  }

  Future<void> _startDownload() async {
    _cancelToken?.cancel('restart');
    final token = CancelToken();
    setState(() {
      _phase = _DownloadPhase.downloading;
      _progress = 0;
      _receivedBytes = 0;
      _totalBytes = _release.fileSizeBytes;
      _errorMessage = null;
      _cancelToken = token;
    });

    try {
      final file = await widget.service.downloadAndVerifyApk(
        release: _release,
        cancelToken: token,
        onProgress: (progress, received, total) {
          if (!mounted) return;
          setState(() {
            _progress = progress;
            _receivedBytes = received;
            _totalBytes = total;
            if (progress >= 0.999) {
              _phase = _DownloadPhase.verifying;
            }
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _downloadedApk = file;
        _phase = _DownloadPhase.ready;
      });
      await _launchInstaller();
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        if (!mounted) return;
        setState(() {
          _phase = _DownloadPhase.idle;
          _errorMessage = 'Unduhan dibatalkan.';
        });
        return;
      }
      if (!mounted) return;
      setState(() {
        _phase = _DownloadPhase.error;
        _errorMessage = 'Gagal mengunduh APK: ${e.message ?? "Kesalahan jaringan"}';
      });
    } on AppUpdateException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _DownloadPhase.error;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _DownloadPhase.error;
        _errorMessage = 'Terjadi kesalahan saat memproses pembaruan.';
      });
    }
  }

  void _cancelDownload() {
    _cancelToken?.cancel('user_cancelled');
  }

  Future<void> _launchInstaller() async {
    final file = _downloadedApk;
    if (file == null) {
      if (!mounted) return;
      setState(() {
        _phase = _DownloadPhase.error;
        _errorMessage =
            'File pembaruan tidak tersedia. Silakan unduh ulang pembaruan.';
      });
      return;
    }

    try {
      final exists = await file.exists();
      final length = exists ? await file.length() : 0;

      if (!exists || length <= 0) {
        if (!mounted) return;
        setState(() {
          _downloadedApk = null;
          _phase = _DownloadPhase.error;
          _errorMessage = exists
              ? 'File APK tidak valid (0 byte). Silakan unduh ulang pembaruan.'
              : 'File APK tidak ditemukan di penyimpanan sementara. Silakan unduh ulang pembaruan.';
        });
        return;
      }

      final res = await widget.service.openInstaller(file);
      if (!mounted) return;
      if (res.type != ResultType.done) {
        setState(() {
          _phase = _DownloadPhase.error;
          _errorMessage =
              'Tidak dapat membuka installer (${res.message}). Pastikan izin "Instal aplikasi tidak dikenal" aktif.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _DownloadPhase.error;
        _errorMessage =
            'Gagal membuka installer: $e. Silakan coba lagi atau unduh ulang pembaruan.';
      });
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final isForced = widget.result.isForced;

    return PopScope(
      canPop: !isForced && _phase != _DownloadPhase.downloading,
      child: AlertDialog(
        backgroundColor: LeviathanColors.surfaceSheet,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(
              isForced ? Icons.system_update_alt : Icons.new_releases_rounded,
              color: LeviathanColors.accentPurple,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isForced ? 'Pembaruan Wajib' : 'Pembaruan Tersedia',
                style: const TextStyle(color: Colors.white, fontSize: 18),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Versi baru v${_release.versionName} (+${_release.buildNumber}) • ${_release.channel.toUpperCase()}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Terpasang: v${widget.result.currentVersionName} (+${widget.result.currentBuildNumber})',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.65), fontSize: 12),
              ),
              if (_release.changelog.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Perubahan:',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _release.changelog,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ],
              if (_phase == _DownloadPhase.downloading ||
                  _phase == _DownloadPhase.verifying) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(
                  value: _phase == _DownloadPhase.verifying ? null : _progress,
                  backgroundColor: Colors.white12,
                  color: LeviathanColors.accentPurple,
                ),
                const SizedBox(height: 8),
                Text(
                  _phase == _DownloadPhase.verifying
                      ? 'Memverifikasi integritas SHA-256...'
                      : '${(_progress * 100).toStringAsFixed(0)}%  (${_formatBytes(_receivedBytes)} / ${_formatBytes(_totalBytes)})',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_phase == _DownloadPhase.downloading)
            TextButton(
              onPressed: _cancelDownload,
              child: const Text('Batal'),
            )
          else ...[
            if (!isForced)
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Nanti'),
              ),
            if (_phase == _DownloadPhase.ready)
              FilledButton(
                onPressed: _launchInstaller,
                child: const Text('Instal Sekarang'),
              )
            else
              FilledButton(
                onPressed: _startDownload,
                child: Text(
                  _phase == _DownloadPhase.error ? 'Coba Lagi' : 'Update Sekarang',
                ),
              ),
          ],
        ],
      ),
    );
  }
}
