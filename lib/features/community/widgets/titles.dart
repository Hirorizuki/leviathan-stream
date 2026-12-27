import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class TitleDef {
  const TitleDef(this.id, this.name, this.desc, this.reqs, this.a, this.b,
      {this.legacy});
  final String id, name, desc;
  final Map<String, int> reqs;
  final Color a, b;

  /// Syarat lama berbasis pesan di room (tidak bertambah lagi).
  final String? legacy;

  static int value(Map<String, dynamic> s, String key) {
    int n(String k) => (s[k] as num? ?? 0).toInt();
    return key == 'episodes'
        ? n('animeEpisodes') + n('donghuaEpisodes')
        : n(key);
  }

  /// Harus selaras dengan fungsi meets() di firestore.rules.
  bool eligible(Map<String, dynamic> s, List<String> equipped) =>
      reqs.entries.every((r) => value(s, r.key) >= r.value) ||
      (legacy != null && value(s, legacy!) >= 50) ||
      (id == 't10' && equipped.contains(id));
}

const titles = <TitleDef>[
  TitleDef('t1', 'Pendatang', 'Mengirim 1 pesan.', {'messages': 1}, Color(0xFF64748B), Color(0xFF475569)),
  TitleDef('t2', 'Penyapa', 'Mengirim 10 pesan.', {'messages': 10}, Color(0xFF16A34A), Color(0xFF15803D)),
  TitleDef('t3', 'Teman Ngobrol', 'Mengirim 50 pesan.', {'messages': 50}, Color(0xFF0D9488), Color(0xFF0E7490)),
  TitleDef('t4', 'Otaku', 'Menonton 10 episode anime.', {'animeEpisodes': 10}, Color(0xFFDB2777), Color(0xFF9D174D), legacy: 'anime'),
  TitleDef('t5', 'Kultivator', 'Menonton 10 episode donghua.', {'donghuaEpisodes': 10}, Color(0xFF059669), Color(0xFF854D0E), legacy: 'donghua'),
  TitleDef('t6', 'Setia', 'Aktif selama 7 hari.', {'days': 7}, Color(0xFF2563EB), Color(0xFF4F46E5)),
  TitleDef('t11', 'Penjelajah', 'Menonton 25 episode anime atau donghua.', {'episodes': 25}, Color(0xFF0284C7), Color(0xFF1E3A8A)),
  TitleDef('t7', 'Suara Komunitas', 'Mengirim 100 pesan.', {'messages': 100}, Color(0xFF7C3AED), Color(0xFFC026D3)),
  TitleDef('t8', 'Veteran', 'Aktif selama 30 hari.', {'days': 30}, Color(0xFFEA580C), Color(0xFFB91C1C)),
  TitleDef('t12', 'Pecinta Anime', 'Menyelesaikan 5 anime.', {'completedAnime': 5}, Color(0xFFE879F9), Color(0xFF7E22CE)),
  TitleDef('t13', 'Teman Nobar', 'Nobar 5 episode.', {'nobarEpisodes': 5}, Color(0xFF5865F2), Color(0xFF312E81)),
  TitleDef('t14', 'Raja Nobar', 'Nobar 25 episode.', {'nobarEpisodes': 25}, Color(0xFFF97316), Color(0xFF7C2D12)),
  TitleDef('t9', 'Sepuh', 'Mengirim 1000 pesan.', {'messages': 1000}, Color(0xFFE11D48), Color(0xFF6D28D9)),
  TitleDef('t10', 'Legenda', 'Menonton 100 episode dan aktif 30 hari.', {'episodes': 100, 'days': 30}, Color(0xFFF59E0B), Color(0xFFDC2626)),
];

const _unit = {
  'messages': 'pesan',
  'animeEpisodes': 'episode anime',
  'donghuaEpisodes': 'episode donghua',
  'episodes': 'episode',
  'days': 'hari aktif',
  'completedAnime': 'anime selesai',
  'nobarEpisodes': 'episode nobar',
};

final userStatsProvider =
    StreamProvider.autoDispose.family<Map<String, dynamic>, String>((ref, uid) {
  return FirebaseFirestore.instance
      .collection('user_stats')
      .doc(uid)
      .snapshots()
      .map((d) => d.data() ?? {});
});

class TitleBadge extends StatelessWidget {
  const TitleBadge(this.name, this.colors,
      {super.key, this.icon, this.border, this.glow = 0});
  final String name;
  final List<Color> colors;
  final IconData? icon;
  final Color? border;
  final double glow;

  factory TitleBadge.of(TitleDef t) => TitleBadge(t.name, [t.a, t.b],
      glow: const {'t7', 't9', 't10'}.contains(t.id) ? 5 : 0);
  static const admin = TitleBadge(
      'ADMIN', [Color(0xFF1D4ED8), Color(0xFF38BDF8), Color(0xFF1D4ED8)],
      icon: Icons.shield_rounded, border: Color(0xFFBAE6FD), glow: 5);
  static const superAdmin = TitleBadge(
      'SUPER ADMIN', [Color(0xFFB45309), Color(0xFF3B0764), Color(0xFFF59E0B)],
      icon: Icons.workspace_premium_rounded, border: Color(0xFFFDE68A), glow: 10);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: colors),
          borderRadius: BorderRadius.circular(4),
          border: border == null ? null : Border.all(color: border!),
          boxShadow: glow > 0
              ? [BoxShadow(color: colors.last, blurRadius: glow)]
              : null,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: Colors.white),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Colors.white)),
          ),
        ]),
      );
}

class TitleScreen extends ConsumerWidget {
  const TitleScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final stats = ref.watch(userStatsProvider(uid)).valueOrNull ?? {};
    final unlocked = List<String>.from(stats['unlocked'] ?? const []);
    final equipped = List<String>.from(stats['equipped'] ?? const [])
        .where(unlocked.contains)
        .toList();

    Future<void> toggle(String id) async {
      final messenger = ScaffoldMessenger.of(context);
      final next = [...equipped];
      if (!next.remove(id)) next.add(id);
      if (next.length > 3) {
        messenger.showSnackBar(
            const SnackBar(content: Text('Maksimal 3 title dipasang')));
        return;
      }
      try {
        await FirebaseFirestore.instance
            .collection('user_stats')
            .doc(uid)
            .set({'equipped': next}, SetOptions(merge: true));
      } catch (e) {
        messenger.showSnackBar(SnackBar(content: Text('Gagal: $e')));
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Title Saya')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: const EdgeInsets.all(12), children: [
            Text(
                '${unlocked.length}/${titles.length} terbuka · ${equipped.length}/3 dipasang'),
            const SizedBox(height: 8),
            for (final t in titles) _card(t, stats, unlocked, equipped, toggle),
          ]),
        ),
      ),
    );
  }

  Widget _card(TitleDef t, Map<String, dynamic> stats, List<String> unlocked,
      List<String> equipped, void Function(String) toggle) {
    final open = unlocked.contains(t.id);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Align(
                    alignment: Alignment.centerLeft, child: TitleBadge.of(t))),
            Icon(open ? Icons.check_circle : Icons.lock_outline,
                size: 18, color: open ? Colors.green : Colors.white38),
          ]),
          const SizedBox(height: 8),
          Text(t.desc),
          for (final r in t.reqs.entries)
            () {
              final have =
                  open ? r.value : TitleDef.value(stats, r.key).clamp(0, r.value);
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Progress: $have/${r.value} ${_unit[r.key]}',
                          style: const TextStyle(fontSize: 12)),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                          value: have / r.value, color: t.a, minHeight: 6),
                    ]),
              );
            }(),
          if (open)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                  onPressed: () => toggle(t.id),
                  child: Text(equipped.contains(t.id) ? 'Lepas' : 'Pasang')),
            ),
        ]),
      ),
    );
  }
}
