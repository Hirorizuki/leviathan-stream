import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'core/network/animein_api.dart';

void main() => runApp(const MaterialApp(home: DebugPage()));

class DebugPage extends StatefulWidget {
  const DebugPage({super.key});
  @override
  State<DebugPage> createState() => _DebugPageState();
}

class _DebugPageState extends State<DebugPage> {
  final _keyword = TextEditingController(text: 'soul');
  String _output = 'Ketik judul donghua, lalu tekan Cek.';

  Future<void> _run() async {
    setState(() => _output = 'Memuat...');
    final out = StringBuffer();
    try {
      final api = AnimeinApi.instance;
      for (final g in await api.genres()) {
        out.writeln('GENRE ${jsonEncode(g)}');
      }
      final home = await api.home();
      for (final s in (home['slider'] as List? ?? [])) {
        out.writeln('SLIDER ${jsonEncode(s)}');
      }
      final rows = await api.movies(keyword: _keyword.text.trim());
      out.writeln('HASIL CARI ${rows.length}');
      if (rows.isNotEmpty) {
        final detail = await api.movie('${(rows.first as Map)['id']}');
        out.writeln('DETAIL ${jsonEncode(detail)}');
      }
    } catch (e) {
      out.writeln('DEBUG ERROR $e');
      if (e is AnimeinError) out.writeln('BODY ${e.data}');
    }
    if (mounted) setState(() => _output = out.toString());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Debug ANIMEIN'), actions: [
          IconButton(
            icon: const Icon(Icons.copy),
            onPressed: () => Clipboard.setData(ClipboardData(text: _output)),
          ),
        ]),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          TextField(controller: _keyword),
          TextButton(onPressed: _run, child: const Text('Cek')),
          SelectableText(_output),
        ]),
      );
}
