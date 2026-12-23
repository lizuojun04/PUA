import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../links/share_intake.dart';
import 'attachments.dart';
import 'connection_state.dart';
import 'draft_store.dart';
import 'hosts_state.dart';

const maxComposerShareChars = 20000;

String get sharedTextFileName => appL10n.fileSharedText;

class ComposeRequest {
  const ComposeRequest({
    this.text = '',
    this.attachments = const [],
    this.problems = const [],
    this.voice = false,
    this.note,
  });

  const ComposeRequest.newChat({this.voice = false})
    : text = '',
      attachments = const [],
      problems = const [],
      note = null;

  final String text;
  final List<DraftAttachment> attachments;

  final List<String> problems;

  final String? note;

  final bool voice;

  static Future<ComposeRequest> fromShare(
    IncomingShare share, {
    Future<Uint8List> Function(String path)? read,
    int heldBytes = 0,
    int maxBytes = maxMessageBytes,
  }) async {
    try {
      final load = read ?? (path) => File(path).readAsBytes();
      final attachments = <DraftAttachment>[];
      final problems = [for (final s in share.skipped) skippedText(s)];
      var used = heldBytes;
      for (final file in share.files) {
        final length = read == null ? _fileLength(file.path) : null;
        if (length != null && used + length > maxBytes) {
          problems.add(appL10n.stateAttachmentTotalLimit);
          if (read == null && share.consumption == null) _discard(file.path);
          continue;
        }
        final Uint8List bytes;
        try {
          bytes = await load(file.path);
        } catch (_) {
          problems.add(appL10n.stateShareReadFailed(file.name));
          continue;
        } finally {
          if (read == null && share.consumption == null) _discard(file.path);
        }
        final attachment = DraftAttachment.sniff(file.name, bytes);
        final problem = attachmentProblem(attachment) ?? attachmentBudgetProblem(used, attachment, limit: maxBytes);
        if (problem != null) {
          problems.add(problem);
        } else {
          attachments.add(attachment);
          used += attachment.size;
        }
      }
      return ComposeRequest(text: share.composedText, attachments: attachments, problems: problems);
    } finally {
      final consumption = share.consumption;
      if (consumption != null) unawaited(consumption.finish());
    }
  }

  static void discardShare(IncomingShare share) {
    final consumption = share.consumption;
    if (consumption != null) {
      unawaited(consumption.finish());
      return;
    }
    for (final file in share.files) {
      _discard(file.path);
    }
  }

  static Future<ComposeRequest> fromFile(
    String path, {
    Future<Uint8List> Function(String path)? read,
    int heldBytes = 0,
    int maxBytes = maxMessageBytes,
  }) async {
    final name = path.split('/').last;
    final length = read == null ? _fileLength(path) : null;
    if (length != null && heldBytes + length > maxBytes) {
      return ComposeRequest(problems: [appL10n.stateAttachmentTotalLimit]);
    }
    try {
      final bytes = await (read ?? (p) => File(p).readAsBytes())(path);
      final attachment = DraftAttachment.sniff(name, bytes);
      final problem = attachmentProblem(attachment) ?? attachmentBudgetProblem(heldBytes, attachment, limit: maxBytes);
      return problem == null ? ComposeRequest(attachments: [attachment]) : ComposeRequest(problems: [problem]);
    } catch (_) {
      return ComposeRequest(problems: [appL10n.stateShareReadFailed(name)]);
    }
  }

  static int? _fileLength(String path) {
    try {
      return File(path).lengthSync();
    } catch (_) {
      return null;
    }
  }

  static void _discard(String path) {
    try {
      final file = File(path);
      final slot = file.parent;
      file.deleteSync();
      if (slot.listSync().isEmpty) slot.deleteSync();
    } catch (_) {
    }
  }
}

String skippedText(SkippedShare skipped) {
  final name = skipped.name;
  return switch (skipped.reason) {
    ShareSkipReason.tooMany => appL10n.stateShareAttachmentLimit(maxAttachments),
    ShareSkipReason.tooLarge =>
      name == null ? appL10n.stateShareFileTooLarge : appL10n.stateShareNamedFileTooLarge(name),
    ShareSkipReason.unreadable => name == null ? appL10n.stateShareFileUnreadable : appL10n.stateShareReadFailed(name),
  };
}

class ComposeInbox extends Notifier<List<ComposeRequest>> {
  @override
  List<ComposeRequest> build() => const [];

  void push(ComposeRequest request) => state = List.unmodifiable([...state, request]);

  ComposeRequest? take() {
    if (state.isEmpty) return null;
    final first = state.first;
    state = List.unmodifiable(state.skip(1));
    return first;
  }
}

final composeInboxProvider = NotifierProvider<ComposeInbox, List<ComposeRequest>>(ComposeInbox.new);

final readyComposeProvider = Provider<ComposeRequest?>((ref) {
  final loaded = ref.watch(draftStoreProvider.select((s) => s.loaded));
  if (!loaded) return null;
  return ref.watch(composeInboxProvider).firstOrNull;
});

bool canStageFiles(HostConnection? connection, HostRef host) =>
    connection?.client.supportsFileUpload ?? host.kind != HostKind.relay;

class MergedDraft {
  const MergedDraft({required this.text, required this.attachments, this.problem});

  final String text;
  final List<DraftAttachment> attachments;

  final String? problem;
}

MergedDraft mergeIntoDraft({
  required String text,
  required List<DraftAttachment> attachments,
  required ComposeRequest request,
  required bool filesAllowed,
}) {
  final problems = [...request.problems];
  var incoming = request.attachments;
  if (!filesAllowed && incoming.any((a) => !a.isImage)) {
    incoming = [
      for (final a in incoming)
        if (a.isImage) a,
    ];
    problems.add(appL10n.stateShareImagesOnly);
  }

  var held = totalAttachmentBytes(attachments);
  final budgeted = <DraftAttachment>[];
  for (final a in incoming) {
    final over = attachmentBudgetProblem(held, a);
    if (over != null) {
      problems.add(over);
      continue;
    }
    held += a.size;
    budgeted.add(a);
  }
  incoming = budgeted;

  var shared = request.text.trim();
  if (shared.length > maxComposerShareChars) {
    if (filesAllowed && attachments.length + incoming.length < maxAttachments) {
      final textFile = DraftAttachment.sniff(sharedTextFileName, Uint8List.fromList(utf8.encode(shared)));
      if (attachmentBudgetProblem(held, textFile) == null) {
        incoming = [textFile, ...incoming];
        held += textFile.size;
        shared = '';
      } else {
        shared = _cut(shared, maxComposerShareChars);
        problems.add(appL10n.stateShareTextTruncated(maxComposerShareChars));
      }
    } else {
      shared = _cut(shared, maxComposerShareChars);
      problems.add(appL10n.stateShareTextTruncated(maxComposerShareChars));
    }
  }

  final room = maxAttachments - attachments.length;
  final added = incoming.take(room < 0 ? 0 : room).toList();
  if (added.length < incoming.length) {
    problems.add(appL10n.stateShareAttachmentLimit(maxAttachments));
  }

  final kept = text.trimRight();
  final nextText = kept.isEmpty
      ? shared
      : shared.isEmpty
      ? text
      : '$kept\n\n$shared';
  return MergedDraft(
    text: nextText,
    attachments: added.isEmpty ? attachments : [...attachments, ...added],
    problem: problems.firstOrNull,
  );
}

String _cut(String text, int max) {
  var end = max;
  final last = text.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return text.substring(0, end);
}
