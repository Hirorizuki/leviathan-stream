import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../core/network/hidoristream_adapter.dart';
import '../../../core/security/network_security_guard.dart';
import '../models/stream_models.dart';

/// Draws an external SRT/WebVTT track on top of the video. It only listens to
/// the controller, so quality hot-swaps need no extra wiring.
class SubtitleOverlay extends StatefulWidget {
  const SubtitleOverlay({
    super.key,
    required this.controller,
    required this.tracks,
  });

  final VideoPlayerController controller;
  final List<SubtitleTrack> tracks;

  @override
  State<SubtitleOverlay> createState() => _SubtitleOverlayState();
}

class _SubtitleOverlayState extends State<SubtitleOverlay> {
  List<Caption> _captions = const <Caption>[];
  String? _url;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(SubtitleOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  /// Indonesian first, then whatever the source lists first.
  SubtitleTrack? get _preferred {
    for (final track in widget.tracks) {
      if (track.language.toLowerCase().startsWith('indo')) return track;
    }
    return widget.tracks.firstOrNull;
  }

  Future<void> _load() async {
    final url = _preferred?.url;
    if (url == _url) return;
    _url = url;
    _captions = const <Caption>[];
    final uri = Uri.tryParse(url ?? '');
    if (uri == null || uri.scheme != 'https') return;
    try {
      if ((await NetworkSecurityService.ensureSafe()).isBlocked) return;
      final response = await Dio().get<String>(
        url!,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 15),
          headers: const <String, String>{'User-Agent': HidoristreamAdapter.userAgent},
        ),
      );
      final text = (response.data ?? '').replaceFirst('\uFEFF', '');
      final ClosedCaptionFile file = text.trimLeft().startsWith('WEBVTT')
          ? WebVTTCaptionFile(text)
          : SubRipCaptionFile(text);
      if (!mounted || _url != url) return;
      setState(() => _captions = file.captions);
    } catch (error) {
      debugPrint('[subtitle] gagal dimuat: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: widget.controller,
      builder: (context, value, _) {
        final position = value.position;
        final text = _captions
            .where((c) => position >= c.start && position <= c.end)
            .map((c) => c.text.replaceAll(RegExp(r'<[^>]*>|\{\\[^}]*\}'), ''))
            .join('\n')
            .trim();
        if (text.isEmpty) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    height: 1.3,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
