import 'package:dio/dio.dart';

/// One-line description of what a failing stream URL actually answers, shown
/// under the player error so release builds can be diagnosed from a screenshot.
/// Only hosts are included, never paths or query tokens.
Future<String> diagnoseStream(String url, Map<String, String> headers) async {
  var uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme != 'https') return 'Diagnosa: URL tidak valid';
  final steps = <String>[];
  try {
    for (var hop = 0; hop < 4; hop++) {
      final response = await Dio().getUri<ResponseBody>(
        uri!,
        options: Options(
          headers: <String, String>{...headers, 'Range': 'bytes=0-1'},
          responseType: ResponseType.stream,
          followRedirects: false,
          validateStatus: (_) => true,
          sendTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
        ),
      );
      // Headers are enough; drop the body without downloading it.
      response.data?.stream.listen((_) {}).cancel();
      final status = response.statusCode ?? 0;
      final location = response.headers.value('location');
      if (status >= 300 && status < 400 && location != null) {
        final next = uri.resolve(location);
        steps.add('$status → ${next.scheme}://${next.host}');
        if (next.scheme != 'https') break;
        uri = next;
        continue;
      }
      final type = response.headers.value('content-type')?.split(';').first;
      steps.add('$status ${type ?? '-'} @ ${uri.host}');
      break;
    }
  } on DioException catch (error) {
    steps.add(error.type.name);
  }
  return 'Diagnosa: ${steps.join(', ')}';
}
