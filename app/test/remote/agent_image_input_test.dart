import 'dart:convert';

import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an image stays an image without session capability metadata', () async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==',
    );
    final images = await fitAgentImages([DraftAttachment.sniff('test.png', png)], null);
    expect(images.single.mediaType, 'image/png');
    expect(images.single.name, 'test.png');
    expect(images.single.bytes, png);
  });
}
