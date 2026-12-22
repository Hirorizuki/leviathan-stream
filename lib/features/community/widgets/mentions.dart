import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

/// Daftar saran username yang muncul saat mengetik "@".
class MentionSuggestions extends StatefulWidget {
  const MentionSuggestions({super.key, required this.controller});
  final TextEditingController controller;

  @override
  State<MentionSuggestions> createState() => _MentionSuggestionsState();
}

class _MentionSuggestionsState extends State<MentionSuggestions> {
  static final _pattern = RegExp(r'(?<![a-zA-Z0-9_])@([a-zA-Z0-9_]{0,20})$');
  String? _query;
  Future<QuerySnapshot<Map<String, dynamic>>>? _future;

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
        if (match == null) return const SizedBox.shrink();
        final q = match.group(1)!.toLowerCase();
        if (q != _query) {
          _query = q;
          _future = FirebaseFirestore.instance
              .collection('usernames')
              .orderBy(FieldPath.documentId)
              .startAt([q])
              .endAt(['$q\uf8ff'])
              .limit(8)
              .get();
        }
        return FutureBuilder(
          future: _future,
          builder: (context, snap) => ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: ListView(shrinkWrap: true, children: [
              for (final d in snap.data?.docs ?? [])
                if (d.data()['uid'] != FirebaseAuth.instance.currentUser?.uid)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.alternate_email, size: 18),
                  title: Text(d.id),
                  onTap: () => _pick(d.id),
                ),
            ]),
          ),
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
