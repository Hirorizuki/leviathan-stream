import 'dart:convert';

int? estimateHlsBytes(String playlist, String quality, {int? durationSeconds}) {
  final height = int.tryParse(
    RegExp(
          r'^(\d{3,4})p?$',
          caseSensitive: false,
        ).firstMatch(quality.trim())?.group(1) ??
        '',
  );
  if (height == null || height <= 0) return null;
  final attribute = RegExp(
    r'\s*([A-Z0-9-]+)\s*=(?:\s*"[^"]*"\s*|([^",]*))(?:,|$)',
    caseSensitive: false,
  );
  final resolution = RegExp(r'^\d+x(\d+)$', caseSensitive: false);
  final segment = RegExp(r'^#EXTINF:\s*(\d+(?:\.\d+)?)\s*(?:,|$)');
  var seconds = 0.0;
  var average = 0;
  var peak = 0;
  for (final raw in const LineSplitter().convert(playlist)) {
    final line = raw.trim();
    final duration = segment.firstMatch(line);
    if (duration != null) seconds += double.tryParse(duration[1]!) ?? 0;
    if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;
    final attrs = <String, String>{};
    var offset = line.indexOf(':') + 1;
    while (offset < line.length) {
      final match = attribute.matchAsPrefix(line, offset);
      if (match == null) break;
      if (match[2] != null) attrs[match[1]!.toUpperCase()] = match[2]!.trim();
      offset = match.end;
    }
    if (resolution.firstMatch(attrs['RESOLUTION'] ?? '')?.group(1) !=
        '$height') {
      continue;
    }
    final avg = int.tryParse(attrs['AVERAGE-BANDWIDTH'] ?? '', radix: 10) ?? 0;
    final max = int.tryParse(attrs['BANDWIDTH'] ?? '', radix: 10) ?? 0;
    if (avg > average) average = avg;
    if (max > peak) peak = max;
  }
  if (seconds == 0) seconds = durationSeconds?.toDouble() ?? 0;
  final bps = average > 0 ? average : (peak * 0.38).round();
  final bytes = seconds * bps / 8;
  return bytes.isFinite && bytes >= 1 ? bytes.round() : null;
}
