
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

/// Tag berbasis nama (untuk yang belum punya username): token -> uid.
/// Spasi di nama diganti spasi tak-putus supaya tetap satu token.
final Map<String, String> _nameTags = {};

/// uid yang di-tag lewat nama di [text].
Set<String> nameMentionUids(String text) => {
  for (final e in _nameTags.entries)
    if (text.contains('@${e.key}')) e.value,
};

/// Buang "username" palsu yang sebenarnya potongan dari tag nama.
List<String> withoutNameTags(List<String> usernames, String text) {
  final rest = _nameTags.keys.fold(text, (t, k) => t.replaceAll('@$k', ' '));
  final lower = rest.toLowerCase();
  return usernames.where((u) => lower.contains('@$u')).toList();
}

class _Person {
  const _Person(this.uid, this.name, this.username);
  final String uid, name, username;
}

/// Daftar saran yang muncul saat mengetik "@": bisa digulir dan dicari
/// lewat nama atau username.
class MentionSuggestions extends StatefulWidget {
  const MentionSuggestions(
      {super.key, required this.controller, required this.channelId});
  final TextEditingController controller;
  final String channelId;

  @override
  State<MentionSuggestions> createState() => _MentionSuggestionsState();
}

class _MentionSuggestionsState extends State<MentionSuggestions> {
  static final _pattern = RegExp(r'(?<![a-zA-Z0-9_])@([^@\n]{0,30})$');
  static final _username = RegExp(r'^[a-z0-9_]{3,20}$');
  Future<List<_Person>>? _people;

  /// Anggota yang pernah membuka komunitas + pengirim 200 pesan terakhir.
  Future<List<_Person>> _load() async {
    final db = FirebaseFirestore.instance;
    final me = FirebaseAuth.instance.currentUser?.uid;
    final found = <String, _Person>{};
    void add(Object? uid, Object? name, Object? username) {
      if (uid is! String || uid == me || found.containsKey(uid)) return;
      final u = username is String && _username.hasMatch(username) ? username : '';
      final n = name is String && name.trim().isNotEmpty ? name.trim() : u;
      if (n.isNotEmpty) found[uid] = _Person(uid, n, u);
    }

    try {
      final members = await db
          .collection('community_members')
          .orderBy('lastSeen', descending: true)
          .limit(300)
          .get();
      for (final d in members.docs) {
        add(d.id, d.data()['name'], d.data()['username']);
      }
    } catch (e) {
      debugPrint('[mention] anggota gagal dimuat: $e');
    }
    final messages = await db
        .collection('community_channels')
        .doc(widget.channelId)
        .collection('messages')
        .orderBy('createdAt', descending: true)
        .limit(200)
        .get();
    for (final d in messages.docs) {
      // senderUsername di pesan bisa berupa awalan email yang tidak diklaim,
      // jadi orang yang hanya dikenal dari pesan di-tag pakai nama.
      add(d.data()['senderId'], d.data()['senderName'], null);
    }
    return found.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  void _pick(_Person p) {
    var token = p.username;
    if (token.isEmpty) {
      token = p.name.replaceAll('@', '').replaceAll(RegExp(r'\s+'), '\u00A0');
      _nameTags[token] = p.uid;
    }
    final value = widget.controller.value;
    final cursor = value.selection.baseOffset;
    final head = value.text
        .substring(0, cursor)
        .replaceFirstMapped(_pattern, (_) => '@$token ');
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
        return FutureBuilder<List<_Person>>(
          future: _people ??= _load(),
          builder: (context, snap) {
            final found = (snap.data ?? const <_Person>[])
                .where((p) =>
                    p.username.contains(q) || p.name.toLowerCase().contains(q))
                .toList();
            if (found.isEmpty) {
              // Sudah lanjut mengetik kalimat biasa: sembunyikan.
              if (!snap.hasData || q.contains(' ') || q.contains('\u00A0')) {
                return const SizedBox.shrink();
              }
              return const ListTile(
                  dense: true, title: Text('Tidak ada pengguna cocok'));
            }
            return ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: Scrollbar(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: found.length,
                  itemBuilder: (context, i) {
                    final p = found[i];
                    return ListTile(
                      dense: true,
                      leading: CircleAvatar(
                          radius: 14,
                          child: Text(p.name.characters.first.toUpperCase())),
                      title: Text(p.name),
                      subtitle:
                          p.username.isEmpty ? null : Text('@${p.username}'),
                      onTap: () => _pick(p),
                    );
                  },
                ),
              ),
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
    RegExp(r'(?<![a-zA-Z0-9_])@[^ \n\t@]{1,40}'),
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
