import 'package:flutter_test/flutter_test.dart';
import 'package:leviathan/core/network/mirainime_parser.dart';

void main() {
  test('balancedJson membaca objek bersarang dengan kurung di dalam string', () {
    const html = '<script>window.b2PlayerOptions = '
        '{"title":"a } b","streamTokens":{"exp":1,"sigs":{"2":"x"}}};</script>';
    final data = MirainimeParser.balancedJson(html, 'window.b2PlayerOptions');
    expect(data?['title'], 'a } b');
    expect((data?['streamTokens'] as Map)['sigs'], {'2': 'x'});
  });

  test('detail mengurutkan episode JSON-LD dan membentuk episode_id', () {
    const html = '<script type="application/ld+json">'
        '{"@type":"ItemList","name":"Daftar Episode","itemListElement":['
        '{"position":2,"item":{"episodeNumber":2,"name":"Dua"}},'
        '{"position":1,"item":{"episodeNumber":1,"name":"Satu"}}]}</script>';
    final episodes =
        MirainimeParser.detail(html, 'contoh')['episodes'] as List;
    expect(
      episodes.map((e) => (e as Map)['episode_id']),
      ['contoh-ep-1', 'contoh-ep-2'],
    );
  });

  test('slugOf menerima slug maupun URL', () {
    expect(MirainimeParser.slugOf('https://mirainime.com/anime/abc/episode/3'),
        'abc');
    expect(MirainimeParser.slugOf('abc'), 'abc');
  });

  test('section mengabaikan judul di meta dan sidebar', () {
    const html = '<link title="Episode Terbaru"><span>Jadwal Tayang</span>'
        '<section><h2 class="x">Episode Terbaru</h2>isi</section>sisa';
    expect(MirainimeParser.section(html, 'Episode Terbaru'), 'isi');
    expect(MirainimeParser.section(html, 'Tidak Ada'), '');
  });

  test('todaySchedule membaca jam dan episode', () {
    const html = '<section><h2>Tayang Hari Ini</h2>'
        '<a href="/anime/abc" class="group"><img src="/p.webp" alt="Abc">'
        '<span class="l">06:30</span><span class="r">EP 47</span></a></section>';
    final item = MirainimeParser.todaySchedule(html).single;
    expect(item['id'], 'abc');
    expect(item['air_time'], '06:30');
    expect(item['episode'], 47);
  });
}
