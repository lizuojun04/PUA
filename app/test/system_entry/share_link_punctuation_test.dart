// ignore_for_file: depend_on_referenced_packages
import 'package:dsh_app/links/share_intake.dart';

import 'package:dsh_app/share_code/share_codec.dart';
import 'package:dsh_app/share_code/share_link.dart';
import 'package:dsh_app/share_code/share_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  codecCases();
}

void codecCases() {
  const payload = PluginShare(
    SharedPlugin(name: '@deepseek-ai/dsh-experimental-session-titles-bundle', source: PluginSourceKind.official),
  );
  for (final os in ['android']) {
    test('$os incoming text keeps its original content and platform extraction policy', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final code = encodeShareCode(payload);
        final url = ShareLink.inline(ShareKind.plugin, code).webLink;
        final text = '试试这个：$url。';
        final share = IncomingShare(text: text);
        expect(share.text, text);
        expect(share.composedText, text);
        expect(share.shareLink!.code, '$code。');
        expect(() => decodeShareCode(share.shareLink!.code!), throwsA(isA<ShareDecodeException>()));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
