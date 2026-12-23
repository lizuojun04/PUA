import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/l10n.dart';
import '../../share_code/conversation_html.dart';
import '../../share_code/conversation_share.dart' show prefixKeepingPairs;
import '../../share_code/share_codec.dart' show shareFileExtension, shareFileMime;
import '../share_hosted/hosted_link_maker.dart' show hostedConversationLinkMaker;
import '../../state/artifacts.dart' show FilesChannel, filesChannelProvider;

export '../share_hosted/manage_links_button.dart' show ManageLinksButton;

enum ConversationFormat {
  file,

  page,

  markdown;

  String get extension => switch (this) {
    file => shareFileExtension,
    page => 'html',
    markdown => 'md',
  };

  String get mime => switch (this) {
    file => shareFileMime,
    page => conversationHtmlMime,
    markdown => 'text/markdown',
  };

  bool get carriesFile => this != markdown;
}

class ConversationOut {
  ConversationOut({
    required this.files,
    Future<Directory> Function()? cacheRoot,
    Future<void> Function(ShareParams params)? share,
  }) : _cacheRoot = cacheRoot ?? getTemporaryDirectory,
       _share = share ?? _systemShare;

  final FilesChannel files;
  final Future<Directory> Function() _cacheRoot;
  final Future<void> Function(ShareParams params) _share;

  static Future<void> _systemShare(ShareParams params) async {
    await SharePlus.instance.share(params);
  }

  static String fileName(String title, ConversationFormat format) => '${fileStem(title)}.${format.extension}';

  Future<File> write(String name, String content) async {
    final dir = Directory('${(await _cacheRoot()).path}/conversation');
    await dir.create(recursive: true);
    final old = dir.listSync().whereType<File>().toList()
      ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    for (final file in old.skip(4)) {
      try {
        file.deleteSync();
      } catch (_) {}
    }
    final file = File('${dir.path}/$name');
    await file.writeAsString(content, flush: true);
    return file;
  }

  Future<void> shareFile(File file, ConversationFormat format) => _share(
    ShareParams(
      files: [XFile(file.path, mimeType: format.mime, name: file.uri.pathSegments.last)],
    ),
  );

  Future<void> shareText(String text) => _share(ShareParams(text: text));

  Future<String> save(String name, String content, ConversationFormat format) async {
    final dir = await Directory('${(await _cacheRoot()).path}/conversation').create(recursive: true);
    final operation = await dir.createTemp('save-');
    try {
      final file = File('${operation.path}/$name');
      await file.writeAsString(content, flush: true);
      return await files.saveToDownloads(file.path, name: name, mime: format.mime);
    } finally {
      try {
        await operation.delete(recursive: true);
      } catch (_) {
      }
    }
  }
}

final conversationOutProvider = Provider<ConversationOut>(
  (ref) => ConversationOut(files: ref.watch(filesChannelProvider)),
);

String fileStem(String title) {
  final cleaned = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (cleaned.isEmpty) return appL10n.fileChatFallback;
  return cleaned.length <= 40 ? cleaned : prefixKeepingPairs(cleaned, 40).trim();
}


enum LinkExpiry {
  week,
  month,
  forever;

  String get label => switch (this) {
    LinkExpiry.week => appL10n.viewLinkWeek,
    LinkExpiry.month => appL10n.viewLinkMonth,
    LinkExpiry.forever => appL10n.viewLinkForever,
  };
}

/// A hosted link: `https://<host>/c/<id>#k=<key>`.
class ConversationLink {
  const ConversationLink({required this.url, this.expiresAt, this.id, this.locallySaved = true});

  final bool locallySaved;

  final Uri url;

  final DateTime? expiresAt;

  final String? id;

  String get display => '${url.host}${url.path}';
}

class ConversationLinkRestoreUnsaved implements Exception {
  const ConversationLinkRestoreUnsaved();
}

abstract class ConversationLinkMaker {
  Future<ConversationLink> upload(Uint8List fileBytes, LinkExpiry expiry, {required String title});

  Future<void> revoke(ConversationLink link);

  Future<void> restore(ConversationLink link);

  Duration get undoWindow;
}

final conversationLinkMakerProvider = Provider<ConversationLinkMaker?>(hostedConversationLinkMaker);

Uint8List conversationFileBytes(String fileText) => Uint8List.fromList(utf8.encode(fileText));
