import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../theme/leviathan_colors.dart';
import 'liquid_glass.dart';

enum LeviathanToastTone {
  info,
  success,
  accent,
  warning,
  error,
}

OverlayEntry? _activeToastEntry;
Timer? _activeToastTimer;

/// Displays an iOS 26 Liquid Glass floating top pill notification banner
/// directly below the status bar (replaces plain white Android SnackBars).
void showLeviathanToast(
  BuildContext context, {
  required String message,
  String? subtitle,
  IconData? icon,
  LeviathanToastTone tone = LeviathanToastTone.info,
  Duration duration = const Duration(milliseconds: 2400),
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  _dismissActiveToast();

  final entryKey = GlobalKey<_LeviathanToastBannerState>();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (overlayContext) => _LeviathanToastBanner(
      key: entryKey,
      message: message,
      subtitle: subtitle,
      icon: icon ?? _defaultIconFor(tone),
      tone: tone,
      onDismissed: () {
        if (_activeToastEntry == entry) {
          _activeToastEntry = null;
          entry.remove();
        }
      },
    ),
  );

  _activeToastEntry = entry;
  overlay.insert(entry);

  _activeToastTimer = Timer(duration, () {
    entryKey.currentState?.dismiss();
  });
}

void _dismissActiveToast() {
  _activeToastTimer?.cancel();
  _activeToastTimer = null;
  final prev = _activeToastEntry;
  _activeToastEntry = null;
  prev?.remove();
}

IconData _defaultIconFor(LeviathanToastTone tone) {
  switch (tone) {
    case LeviathanToastTone.success:
      return LucideIcons.check;
    case LeviathanToastTone.accent:
      return LucideIcons.bell;
    case LeviathanToastTone.warning:
      return LucideIcons.triangle_alert;
    case LeviathanToastTone.error:
      return LucideIcons.circle_alert;
    case LeviathanToastTone.info:
      return LucideIcons.info;
  }
}

Color _accentColorFor(LeviathanToastTone tone) {
  switch (tone) {
    case LeviathanToastTone.success:
      return LeviathanColors.successEmerald;
    case LeviathanToastTone.accent:
      return LeviathanColors.primaryPurple;
    case LeviathanToastTone.warning:
      return LeviathanColors.warningAmber;
    case LeviathanToastTone.error:
      return LeviathanColors.errorCrimson;
    case LeviathanToastTone.info:
      return LeviathanColors.accentPurple;
  }
}

class _LeviathanToastBanner extends StatefulWidget {
  const _LeviathanToastBanner({
    super.key,
    required this.message,
    this.subtitle,
    required this.icon,
    required this.tone,
    required this.onDismissed,
  });

  final String message;
  final String? subtitle;
  final IconData icon;
  final LeviathanToastTone tone;
  final VoidCallback onDismissed;

  @override
  State<_LeviathanToastBanner> createState() => _LeviathanToastBannerState();
}

class _LeviathanToastBannerState extends State<_LeviathanToastBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 220),
    );
    final curved = CurvedAnimation(
      parent: _controller,
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      reverseCurve: Curves.easeIn,
    );
    _opacity = curved;
    _slide = Tween<Offset>(
      begin: const Offset(0, -0.45),
      end: Offset.zero,
    ).animate(curved);
    _controller.forward();
  }

  Future<void> dismiss() async {
    if (_dismissing || !mounted) return;
    _dismissing = true;
    await _controller.reverse();
    if (mounted) {
      widget.onDismissed();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    final accent = _accentColorFor(widget.tone);

    return Positioned(
      top: topInset + 10,
      left: 18,
      right: 18,
      child: Material(
        color: Colors.transparent,
        child: FadeTransition(
          opacity: _opacity,
          child: SlideTransition(
            position: _slide,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: GestureDetector(
                  onTap: dismiss,
                  onVerticalDragEnd: (details) {
                    if ((details.primaryVelocity ?? 0) < -80) {
                      dismiss();
                    }
                  },
                  child: LiquidGlassSurface(
                    borderRadius: BorderRadius.circular(22),
                    blurSigma: 8,
                    tintAlpha: 0.42,
                    tintColor: const Color(0xD9121624),
                    borderWidth: 1.2,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.18),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: accent.withValues(alpha: 0.42),
                            ),
                          ),
                          child: Icon(
                            widget.icon,
                            size: 13.5,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.message,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: LeviathanColors.textPrimary,
                                  fontSize: 12.8,
                                  fontWeight: FontWeight.w600,
                                  height: 1.3,
                                ),
                              ),
                              if (widget.subtitle != null &&
                                  widget.subtitle!.trim().isNotEmpty) ...[
                                const SizedBox(height: 1.5),
                                Text(
                                  widget.subtitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFB8C0D0),
                                    fontSize: 11.2,
                                    fontWeight: FontWeight.w400,
                                    height: 1.25,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
