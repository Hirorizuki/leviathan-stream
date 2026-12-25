import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

/// Banner pin ala WhatsApp: ketuk untuk lompat, lalu pindah ke pin berikutnya.
class PinnedBanner extends StatefulWidget {
  const PinnedBanner(
      {super.key, required this.channelId, required this.ids, required this.onTap});
  final String channelId;
  final List<String> ids;
  final ValueChanged<String> onTap;

  @override
  State<PinnedBanner> createState() => _PinnedBannerState();
}

class _PinnedBannerState extends State<PinnedBanner> {
  int _step = 0;

  @override
  Widget build(BuildContext context) {
    final count = widget.ids.length;
    final id = widget.ids[count - 1 - _step % count];
    return Material(
      color: Colors.white10,
      child: StreamBuilder(
        stream: FirebaseFirestore.instance
            .collection('community_channels')
            .doc(widget.channelId)
            .collection('messages')
            .doc(id)
            .snapshots(),
        builder: (context, snap) {
          final data = snap.data?.data();
          final text = data?['isDeleted'] == true
              ? 'Pesan telah dihapus'
              : '${data?['text'] ?? '...'}';
          return ListTile(
            dense: true,
            leading: const Icon(Icons.push_pin_outlined, size: 20),
            title: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing:
                count > 1 ? Text('${_step % count + 1}/$count') : null,
            onTap: () {
              widget.onTap(id);
              setState(() => _step++);
            },
          );
        },
      ),
    );
  }
}
