import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/leviathan_colors.dart';
import '../../core/widgets/liquid_glass.dart';

/// Reaksi emoji yang tersedia di room (sama dengan Omnime).
const kNobarReactions = ['🔥', '😂', '😮', '👏', '❤️'];

const _avatarPalette = <Color>[
  Color(0xFFBE185D),
  Color(0xFF0E7490),
  Color(0xFF15803D),
  Color(0xFFB45309),
  Color(0xFF4338CA),
  Color(0xFF9D174D),
];

/// Warna avatar yang stabil per pengguna. Host selalu memakai warna brand.
Color nobarAvatarColor(String seed, {bool host = false}) {
  if (host) return LeviathanColors.primaryPurple;
  var h = 0;
  for (final c in seed.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return _avatarPalette[h % _avatarPalette.length];
}

String nobarInitial(String name) {
  final t = name.trim();
  return t.isEmpty ? '?' : t[0].toUpperCase();
}

/// Format durasi `m:ss` (atau `h:mm:ss`).
String nobarFmt(Duration d) {
  final s = d.inSeconds % 60;
  final m = d.inMinutes % 60;
  final h = d.inHours;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// Tombol bundar kaca (Liquid Glass) untuk header dan HUD video.
class NobarGlassCircle extends StatelessWidget {
  const NobarGlassCircle({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 32,
    this.iconSize = 14,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: SizedBox(
      width: size,
      height: size,
      child: LiquidGlassSurface(
        borderRadius: BorderRadius.circular(999),
        blurSigma: 6,
        tintAlpha: 0.32,
        borderWidth: 1,
        showShadow: false,
        child: Center(
          child: Icon(icon, size: iconSize, color: Colors.white),
        ),
      ),
    ),
  );
}

/// Tombol pil. `active` = biru/ungu terisi, selain itu chip gelap berbingkai.
class NobarPill extends StatelessWidget {
  const NobarPill({
    super.key,
    required this.label,
    required this.onTap,
    this.active = false,
    this.danger = false,
    this.height = 32,
    this.fontSize = 12,
  });

  final String label;
  final VoidCallback? onTap;
  final bool active;
  final bool danger;
  final double height;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final fg = danger
        ? LeviathanColors.dangerText
        : active
        ? Colors.white
        : LeviathanColors.textPrimary;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: height,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: active ? LeviathanColors.primaryPurple : LeviathanColors.surfacePill,
          borderRadius: BorderRadius.circular(999),
          border: active
              ? null
              : Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            color: fg,
            fontSize: fontSize,
            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// Tombol lompat -10s / +10s di tengah video.
class NobarSeekButton extends StatelessWidget {
  const NobarSeekButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

/// Segmented tab dengan indikator yang bergeser (gaya Omnime).
class NobarSlidingTabs extends StatelessWidget {
  const NobarSlidingTabs({
    super.key,
    required this.activeIndex,
    required this.labels,
    required this.onChanged,
  });

  final int activeIndex;
  final List<String> labels;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final alignX = labels.length <= 1
        ? 0.0
        : -1.0 + (2.0 * activeIndex / (labels.length - 1));
    return Container(
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: LeviathanColors.surfaceCard,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment(alignX, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / labels.length,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: LeviathanColors.primaryPurple,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
          Row(
            children: List<Widget>.generate(labels.length, (i) {
              final active = i == activeIndex;
              return Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 180),
                      style: TextStyle(
                        color: active
                            ? Colors.white
                            : LeviathanColors.textMuted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                      child: Text(
                        labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

/// Kartu status kosong / error dengan tombol aksi opsional.
class NobarStateCard extends StatelessWidget {
  const NobarStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
    decoration: BoxDecoration(
      color: LeviathanColors.surfaceCard,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
    ),
    child: Column(
      children: [
        Icon(icon, size: 28, color: LeviathanColors.textMuted),
        const SizedBox(height: 12),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: LeviathanColors.textPrimary,
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: LeviathanColors.textMuted,
            fontSize: 12.5,
            height: 1.45,
          ),
        ),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 16),
          NobarPill(
            label: actionLabel!,
            active: true,
            height: 36,
            onTap: onAction,
          ),
        ],
      ],
    ),
  );
}

/// Partikel emoji yang naik di atas video (YouTube-Live style).
class NobarEmojiParticle {
  const NobarEmojiParticle({
    required this.id,
    required this.emoji,
    required this.jitter,
    required this.phase,
  });

  factory NobarEmojiParticle.random(int id, String emoji, math.Random rnd) =>
      NobarEmojiParticle(
        id: id,
        emoji: emoji,
        jitter: rnd.nextDouble() * 36 - 18,
        phase: rnd.nextDouble() * math.pi * 2,
      );

  final int id;
  final String emoji;
  final double jitter;
  final double phase;
}

class NobarEmojiBurst extends StatefulWidget {
  const NobarEmojiBurst({
    super.key,
    required this.particle,
    required this.onDone,
  });

  final NobarEmojiParticle particle;
  final VoidCallback onDone;

  @override
  State<NobarEmojiBurst> createState() => _NobarEmojiBurstState();
}

class _NobarEmojiBurstState extends State<NobarEmojiBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )..addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onDone();
    });
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, child) {
            final t = _ctrl.value;
            final dy = -112.0 * Curves.easeOutCubic.transform(t);
            final dx =
                widget.particle.jitter +
                math.sin(t * math.pi * 2.5 + widget.particle.phase) * 10.0;
            final scale = t < 0.18
                ? 0.4 + (t / 0.18) * 0.72
                : (t < 0.35 ? 1.12 - ((t - 0.18) / 0.17) * 0.12 : 1.0);
            final opacity = t < 0.14
                ? (t / 0.14)
                : (t > 0.70 ? (1.0 - (t - 0.70) / 0.30) : 1.0);
            return Transform.translate(
              offset: Offset(dx, dy),
              child: Opacity(
                opacity: opacity.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: scale.clamp(0.4, 1.2),
                  child: child,
                ),
              ),
            );
          },
          child: Text(
            widget.particle.emoji,
            style: const TextStyle(
              fontSize: 24,
              shadows: [
                Shadow(
                  color: Color(0x88000000),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Satu pesan di tab Obrolan. Pesan host diberi kartu gelap.
class NobarChatRow extends StatelessWidget {
  const NobarChatRow({
    super.key,
    required this.name,
    required this.text,
    required this.time,
    required this.host,
    required this.color,
  });

  final String name;
  final String text;
  final String time;
  final bool host;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(horizontal: 12, vertical: host ? 10 : 6),
    decoration: host
        ? BoxDecoration(
            color: LeviathanColors.surfaceCard,
            borderRadius: BorderRadius.circular(14),
          )
        : null,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Text(
            nobarInitial(name),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: host
                            ? LeviathanColors.textPrimary
                            : LeviathanColors.textSecondary,
                        fontSize: 12.5,
                        fontWeight: host ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                  ),
                  if (host) ...[
                    const SizedBox(width: 6),
                    const NobarHostBadge(),
                  ],
                  const SizedBox(width: 6),
                  Text(
                    time,
                    style: const TextStyle(
                      color: Color(0xFF7A6E8C),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                text,
                style: const TextStyle(
                  color: Color(0xFFF1EBFA),
                  fontSize: 13,
                  height: 1.38,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class NobarHostBadge extends StatelessWidget {
  const NobarHostBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
    decoration: BoxDecoration(
      color: LeviathanColors.primaryPurple.withValues(alpha: 0.2),
      borderRadius: BorderRadius.circular(999),
    ),
    child: const Text(
      'HOST',
      style: TextStyle(
        color: LeviathanColors.accentPurple,
        fontSize: 9.5,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

/// Baris peserta dengan titik status (Aktif / Sinkron).
class NobarParticipantRow extends StatelessWidget {
  const NobarParticipantRow({
    super.key,
    required this.name,
    required this.subtitle,
    required this.host,
    required this.color,
    required this.statusText,
    required this.statusColor,
  });

  final String name;
  final String subtitle;
  final bool host;
  final Color color;
  final String statusText;
  final Color statusColor;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 60,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Text(
              nobarInitial(name),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: LeviathanColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: host
                        ? LeviathanColors.accentPurple
                        : LeviathanColors.textMuted,
                    fontSize: 11.5,
                    fontWeight: host ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                statusText,
                style: const TextStyle(
                  color: LeviathanColors.textMuted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Baris "X sedang mengetik…" di atas composer obrolan.
class NobarTypingRow extends StatelessWidget {
  const NobarTypingRow({super.key, required this.names});

  final List<String> names;

  @override
  Widget build(BuildContext context) {
    final who = names.length == 1 ? names.first : '${names.length} orang';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6, left: 4),
      child: Text(
        '$who sedang mengetik…',
        style: const TextStyle(
          color: LeviathanColors.textMuted,
          fontSize: 12,
          fontStyle: FontStyle.italic,
        ),
      ),
    );
  }
}
