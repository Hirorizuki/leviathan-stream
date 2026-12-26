import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/widgets/leviathan_toast.dart';
import '../services/avatar_service.dart';

/// Bagian atas kartu profil dengan latar dari galeri.
class CoverHeader extends StatefulWidget {
  const CoverHeader({super.key, required this.uid, required this.child});
  final String? uid;
  final Widget child;

  @override
  State<CoverHeader> createState() => _CoverHeaderState();
}

class _CoverHeaderState extends State<CoverHeader> {
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _stream;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(CoverHeader old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _listen();
  }

  void _listen() {
    final uid = widget.uid;
    _stream = uid == null
        ? null
        : FirebaseFirestore.instance.collection('users').doc(uid).snapshots();
  }

  Future<void> _run(Future<Object?> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        showLeviathanToast(context, message: 'Gagal ganti latar: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _menu(bool hasCover) async {
    if (!hasCover) return _run(changeCover);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('Ganti latar'),
              onTap: () => Navigator.pop(ctx, 'change'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Hapus latar'),
              onTap: () => Navigator.pop(ctx, 'remove'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'change') await _run(changeCover);
    if (choice == 'remove') await _run(removeCover);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) {
        final url = snap.data?.data()?['coverUrl'] as String?;
        final hasCover = url != null && url.isNotEmpty;
        return Stack(
          children: [
            if (hasCover) ...[
              Positioned.fill(
                child: Image.network(
                  url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
              // Lapisan gelap supaya teks tetap terbaca.
              const Positioned.fill(
                child: ColoredBox(color: Color(0x80000000)),
              ),
            ],
            widget.child,
            if (widget.uid != null)
              Positioned(
                top: 8,
                right: 8,
                child: IconButton(
                  tooltip: 'Latar profil',
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  onPressed: _busy ? null : () => _menu(hasCover),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(
                          Icons.wallpaper_rounded,
                          size: 18,
                          color: Colors.white,
                        ),
                ),
              ),
          ],
        );
      },
    );
  }
}
