import 'replay_viewer.g.dart';

const conversationHtmlMime = 'text/html';

String conversationHtml(String fileText, {required String title}) {
  final data = fileText
      .trim()
      .replaceAll('<', r'\u003c')
      .replaceAll('>', r'\u003e')
      .replaceAll('&', r'\u0026')
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');
  return replayViewerPage.replaceAllMapped(
    RegExp('__DSHGO_(TITLE|DATA)__'),
    (match) => match[1] == 'TITLE' ? '${_escape(title)} · PUA' : data,
  );
}

String _escape(String text) =>
    text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
