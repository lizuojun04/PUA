@TestOn('linux')
library;

import 'dart:io';

import 'package:dsh_app/desktop/local_computer.dart';
import 'package:dsh_app/desktop/native/files_channel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the launcher supplies a stable Node location independent of the AppImage mount', () {
    final place = LocalHostPlace.ofThisComputer();
    expect(place.home.path, Platform.environment['HOME']);
    expect(place.bundledNode, Platform.environment['PUA_NODE_BIN']);
  });

  test('Linux opens documents and directories but reveals launchers and executables in their folder', () async {
    final dir = await Directory.systemTemp.createTemp('pua-test-');
    addTearDown(() => dir.delete(recursive: true));
    final document = await File('${dir.path}/测试 图片.png').create();
    expect(await linuxOpenTarget(document), document.path);
    expect(await linuxOpenTarget(File(dir.path)), dir.path);

    final link = await Link('${dir.path}/preview.png').create((await File('${dir.path}/app.desktop').create()).path);
    expect(await linuxOpenTarget(File(link.path)), dir.path);
    await Process.run('chmod', ['+x', document.path]);
    expect(await linuxOpenTarget(document), dir.path);
  });
}
