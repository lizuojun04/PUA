import 'package:dsh_app/links/chat_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const id = '67123456abcdef0123456789';
  test('extracts only complete RedNote IDs from official web links', () {
    expect(
      redNoteWebLink(Uri.parse('xhsdiscover://item/$id?source=test')).toString(),
      'https://www.xiaohongshu.com/explore/$id?source=test',
    );
    expect(redNoteWebLink(Uri.parse('xhsdiscover://settings/$id')), isNull);
    for (final route in ['explore', 'discovery/item', 'search_result', 'user/profile/$id']) {
      expect(redNoteId(Uri.parse('https://www.xiaohongshu.com/$route/$id?source=test')), id);
    }
    for (final url in [
      'https://xiaohongshu.com.example.org/explore/$id',
      'https://notxiaohongshu.com/explore/$id',
      'https://www.xiaohongshu.com/explore/abc',
      'https://user@www.xiaohongshu.com/explore/$id',
      'file://www.xiaohongshu.com/explore/$id',
    ]) {
      expect(redNoteId(Uri.parse(url)), isNull);
    }
  });
  test('short links stop at the note, preserve query and do not follow off-site redirects', () async {
    final original = Uri.parse('http://xhslink.com/a/abc');
    final target = Uri.parse('https://www.xiaohongshu.com/explore/$id?source=a%2Bb');
    expect(
      await resolveRedNoteLink(original, (uri) async {
        expect(uri.scheme, 'https');
        return target;
      }),
      target,
    );
    expect(await resolveRedNoteLink(original, (_) async => Uri.parse('https://example.org/download.apk')), original);
    expect(await resolveRedNoteLink(original, (uri) async => uri), original);
  });
}
