
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

/// Daftar saran username yang muncul saat mengetik "@".
class MentionSuggestions extends StatefulWidget {
  const MentionSuggestions(
      {super.key, required this.controller, required this.channelId});
  final TextEditingController controller;
  final String channelId;

  @override
  State<MentionSuggestions> createState() => _MentionSuggestionsState();
}

class _MentionSuggestionsState extends State<MentionSuggestions> {
  static final _pattern = RegExp(r'(?<![a-zA-Z0-9_])@([a-zA-Z0-9_]{0,20})$');
  Future<Map<String, String>>? _people;

  /// username -> nama, dari 200 pesan terakhir di room ini.
  Future<Map<String, String>> _load() async {
    final snap = await FirebaseFirestore.instance
        .collection('community_channels')
        .doc(widget.channelId)
        .collection('messages')
        .orderBy('createdAt', descending: true)
        .limit(200)
        .get();
    final me = FirebaseAuth.instance.currentUser?.uid;
    final valid = RegExp(r'^[a-z0-9_]{3,20}$');
    return {
      for (final d in snap.docs)
        if (d.data()['senderId'] != me &&
            valid.hasMatch('${d.data()['senderUsername']}'))
          '${d.data()['senderUsername']}': '${d.data()['senderName']}',
    };
  }

  void _pick(String name) {
    final value = widget.controller.value;
    final cursor = value.selection.baseOffset;
    final head = value.text.substring(0, cursor).replaceFirst(_pattern, '@$name ');
    widget.controller.value = TextEditingValue(
      text: head + value.text.substring(cursor),
      selection: TextSelection.collapsed(offset: head.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.controller,
      builder: (context, value, _) {
        final cursor = value.selection.baseOffset;
        final match = cursor < 0
            ? null
            : _pattern.firstMatch(value.text.substring(0, cursor));
        if (match == null) {
          _people = null;
          return const SizedBox.shrink();
        }
        final q = match.group(1)!.toLowerCase();
        return FutureBuilder<Map<String, String>>(
          future: _people ??= _load(),
          builder: (context, snap) {
            final found = (snap.data ?? {})
                .entries
                .where((e) =>
                    e.key.contains(q) || e.value.toLowerCase().contains(q))
                .toList();
            return ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView(shrinkWrap: true, children: [
                if (snap.hasData && found.isEmpty)
                  const ListTile(dense: true, title: Text('Tidak ada pengguna cocok')),
                for (final e in found)
                  ListTile(
                    dense: true,
                    leading: CircleAvatar(
                        radius: 14, child: Text(e.key[0].toUpperCase())),
                    title: Text(e.value),
                    subtitle: Text('@${e.key}'),
                    onTap: () => _pick(e.key),
                  ),
              ]),
            );
          },
        );
      },
    );
  }
}

/// Teks pesan dengan @username diberi warna, seperti WhatsApp.
Widget mentionText(BuildContext context, String text, {String? self}) {
  final color = Theme.of(context).colorScheme.primary;
  final spans = <TextSpan>[];
  text.splitMapJoin(
    RegExp(r'(?<![a-zA-Z0-9_])@[a-zA-Z0-9_]{3,20}'),
    onMatch: (m) {
      final isSelf = m[0]!.substring(1).toLowerCase() == self?.toLowerCase();
      spans.add(TextSpan(
          text: m[0],
          style: isSelf
              ? null
              : TextStyle(color: color, fontWeight: FontWeight.w600)));
      return '';
    },
    onNonMatch: (t) {
      spans.add(TextSpan(text: t));
      return '';
    },
  );
  return Text.rich(TextSpan(children: spans), style: const TextStyle(fontSize: 14));
}
