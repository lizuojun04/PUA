import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../share_code/share_codec.dart' show shareFileExtension, shareFileMime;
import '../share_code/share_link.dart';
import '../share_hosted/hosted_link.dart' show findHostedUrl;
import '../state/android_features.dart';
import 'native_inbox.dart';
import 'share_consumption.dart';

class SharedFile {
  const SharedFile({required this.path, required this.name, this.mime, this.size});

  final String path;

  final String name;
  final String? mime;
  final int? size;

  bool get isShareCode => name.toLowerCase().endsWith('.$shareFileExtension') || mime == shareFileMime;
}

enum ShareSkipReason { tooLarge, unreadable, tooMany }

class SkippedShare {
  const SkippedShare(this.reason, [this.name]);

  final ShareSkipReason reason;

  final String? name;
}

class IncomingShare {
  const IncomingShare({this.text, this.subject, this.files = const [], this.skipped = const [], this.consumption});

  final String? text;

  final String? subject;
  final List<SharedFile> files;
  final List<SkippedShare> skipped;

  final ShareConsumption? consumption;

  bool get isEmpty => (text == null || text!.trim().isEmpty) && files.isEmpty && skipped.isEmpty;

  SharedFile? get shareCodeFile =>
      files.length == 1 && skipped.isEmpty && files.single.isShareCode ? files.single : null;

  Uri? get hostedLink {
    final body = text;
    if (body == null || files.isNotEmpty || skipped.isNotEmpty) return null;
    return findHostedUrl(body);
  }

  ShareLink? get shareLink {
    final body = text;
    if (body == null || files.isNotEmpty || skipped.isNotEmpty) return null;
    final input = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
        ? body.replaceAll(RegExp(r'[。！？；，、（）【】「」“”‘’]'), ' ')
        : body;
    return ShareLink.find(input);
  }

  String get composedText {
    final body = text?.trim() ?? '';
    final title = subject?.trim() ?? '';
    if (body.isEmpty) return '';
    if (title.isEmpty || body.contains(title) || !_isBareLink(body)) {
      return body;
    }
    return '$title\n$body';
  }

  static bool _isBareLink(String text) {
    if (text.contains(RegExp(r'\s'))) return false;
    final uri = Uri.tryParse(text);
    return uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty;
  }

  static IncomingShare? parse(Object? raw) {
    if (raw is! Map) return null;
    String? string(Object? v) => v is String && v.isNotEmpty ? v : null;
    final files = <SharedFile>[
      for (final f in raw['files'] is List ? raw['files'] as List : const [])
        if (f is Map && string(f['path']) != null && string(f['name']) != null)
          SharedFile(
            path: f['path'] as String,
            name: f['name'] as String,
            mime: string(f['mime']),
            size: f['size'] is int ? f['size'] as int : null,
          ),
    ];
    final skipped = <SkippedShare>[
      for (final s in raw['skipped'] is List ? raw['skipped'] as List : const [])
        if (s is Map)
          SkippedShare(switch (s['reason']) {
            'too_large' => ShareSkipReason.tooLarge,
            'too_many' => ShareSkipReason.tooMany,
            _ => ShareSkipReason.unreadable,
          }, string(s['name'])),
    ];
    final share = IncomingShare(
      text: string(raw['text']),
      subject: string(raw['subject']),
      files: files,
      skipped: skipped,
    );
    return share.isEmpty ? null : share;
  }
}

class ShareIntake extends NativeInbox<IncomingShare> {
  ShareIntake({MethodChannel? channel, bool ohos = false}) : this._(channel ?? const MethodChannel('dsh/share'), ohos);

  ShareIntake._(super.channel, bool ohos)
    : super(method: 'share', parse: ohos ? (raw) => _ownedShare(raw, channel) : IncomingShare.parse);

  static IncomingShare? _ownedShare(Object? raw, MethodChannel channel) {
    final share = IncomingShare.parse(raw);
    if (share == null || raw is! Map || !raw.containsKey('shareId')) return share;
    final lease = ShareConsumption.register(raw['shareId'], [for (final file in share.files) file.path], channel);
    if (lease == null) return null;
    return IncomingShare(
      text: share.text,
      subject: share.subject,
      files: share.files,
      skipped: share.skipped,
      consumption: lease,
    );
  }

  Stream<IncomingShare> get shares => stream;
}

final shareIntakeProvider = Provider<ShareIntake>((ref) {
  final intake = ShareIntake(ohos: ref.read(operatingSystemProvider) == 'ohos');
  ref.onDispose(intake.dispose);
  return intake;
});
