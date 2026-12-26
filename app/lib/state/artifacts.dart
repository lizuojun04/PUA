import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../runtime/local_paths.dart';
import 'agent_workspace.dart';
import 'session_hub.dart';
import 'chat_state.dart';
import 'connection_state.dart';
import 'settings_state.dart';

enum ArtifactKind {
  image,
  pdf,
  document,
  spreadsheet,
  slides,
  archive,
  audio,
  video,
  web,
  markdown,
  text,
  other;

  String get label => switch (this) {
    image => appL10n.stateArtifactImage,
    pdf => 'PDF',
    document => appL10n.stateArtifactDocument,
    spreadsheet => appL10n.stateArtifactSheet,
    slides => appL10n.stateArtifactSlides,
    archive => appL10n.stateArtifactArchive,
    audio => appL10n.stateArtifactAudio,
    video => appL10n.stateArtifactVideo,
    web => appL10n.stateArtifactWeb,
    markdown => 'Markdown',
    text => appL10n.stateArtifactText,
    other => appL10n.stateArtifactFile,
  };
}

final _kinds = <String, ArtifactKind>{
  for (final e in ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'heic', 'heif', 'avif', 'tif', 'tiff', 'ico', 'svg'])
    e: ArtifactKind.image,
  'pdf': ArtifactKind.pdf,
  for (final e in ['doc', 'docx', 'odt', 'rtf', 'pages', 'wps', 'epub']) e: ArtifactKind.document,
  for (final e in ['xls', 'xlsx', 'ods', 'csv', 'tsv', 'numbers', 'et']) e: ArtifactKind.spreadsheet,
  for (final e in ['ppt', 'pptx', 'odp', 'key', 'dps']) e: ArtifactKind.slides,
  for (final e in ['zip', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z', 'rar', 'zst', 'apk']) e: ArtifactKind.archive,
  for (final e in ['mp3', 'wav', 'm4a', 'aac', 'flac', 'ogg', 'opus', 'amr', 'mid', 'midi']) e: ArtifactKind.audio,
  for (final e in ['mp4', 'mov', 'webm', 'mkv', 'avi', 'm4v', '3gp']) e: ArtifactKind.video,
  for (final e in ['html', 'htm', 'mhtml']) e: ArtifactKind.web,
  for (final e in ['md', 'markdown']) e: ArtifactKind.markdown,
  for (final e in ['txt', 'log']) e: ArtifactKind.text,
};

const _otherArtifacts = {'ics', 'vcf'};

const _mimes = <String, String>{
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'bmp': 'image/bmp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'avif': 'image/avif',
  'tif': 'image/tiff',
  'tiff': 'image/tiff',
  'ico': 'image/x-icon',
  'svg': 'image/svg+xml',
  'pdf': 'application/pdf',
  'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'odt': 'application/vnd.oasis.opendocument.text',
  'rtf': 'application/rtf',
  'epub': 'application/epub+zip',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ods': 'application/vnd.oasis.opendocument.spreadsheet',
  'csv': 'text/csv',
  'tsv': 'text/tab-separated-values',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'odp': 'application/vnd.oasis.opendocument.presentation',
  'zip': 'application/zip',
  'gz': 'application/gzip',
  'tgz': 'application/gzip',
  'tar': 'application/x-tar',
  'bz2': 'application/x-bzip2',
  'xz': 'application/x-xz',
  '7z': 'application/x-7z-compressed',
  'rar': 'application/vnd.rar',
  'apk': 'application/vnd.android.package-archive',
  'mp3': 'audio/mpeg',
  'wav': 'audio/wav',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'flac': 'audio/flac',
  'ogg': 'audio/ogg',
  'opus': 'audio/opus',
  'amr': 'audio/amr',
  'mid': 'audio/midi',
  'midi': 'audio/midi',
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
  'mkv': 'video/x-matroska',
  'avi': 'video/x-msvideo',
  'm4v': 'video/x-m4v',
  '3gp': 'video/3gpp',
  'html': 'text/html',
  'htm': 'text/html',
  'md': 'text/markdown',
  'markdown': 'text/markdown',
  'txt': 'text/plain',
  'log': 'text/plain',
  'json': 'application/json',
  'xml': 'text/xml',
  'ics': 'text/calendar',
  'vcf': 'text/x-vcard',
};

String _extension(String path) {
  final name = baseName(path);
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
}

const _sandboxPrefix = 'sandbox:/mnt/data/';

bool isSandboxLink(String path) => path.startsWith(_sandboxPrefix);

String? _sandboxName(String path) {
  try {
    final name = Uri.decodeComponent(path.substring(_sandboxPrefix.length));
    if (name.contains(RegExp(r'[\x00-\x1f\x7f\\]')) ||
        name.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
      return null;
    }
    return name;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

String baseName(String path) {
  if (isSandboxLink(path)) path = _sandboxName(path) ?? path;
  final cut = path.lastIndexOf(RegExp(r'[/\\]'));
  return cut < 0 ? path : path.substring(cut + 1);
}

ArtifactKind artifactKindOf(String path) => _kinds[_extension(path)] ?? ArtifactKind.other;

String mimeTypeOf(String path) => _mimes[_extension(path)] ?? 'application/octet-stream';

bool isOfficePath(String path) => const {'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'}.contains(_extension(path));

bool isArtifactPath(String path) {
  final ext = _extension(path);
  if (_otherArtifacts.contains(ext)) return true;
  return switch (_kinds[ext]) {
    null || ArtifactKind.markdown || ArtifactKind.text || ArtifactKind.other => false,
    _ => true,
  };
}

const phoneStorageGuestPath = '/sdcard';

const phoneOutputDir = '$phoneStorageGuestPath/Download/PUA';

enum ArtifactOrigin {
  delivered,

  written,

  linked,

  phoneOutput,
}

class Artifact {
  const Artifact({
    required this.path,
    required this.origin,
    required this.turn,
    this.description,
    this.seq,
    this.bytes,
    this.snapshotImage = false,
  });

  final String path;
  final ArtifactOrigin origin;
  final int turn;

  final bool snapshotImage;

  Artifact withImageSnapshot() => kind != ArtifactKind.image || snapshotImage
      ? this
      : Artifact(
          path: path,
          origin: origin,
          turn: turn,
          description: description,
          seq: seq,
          bytes: bytes,
          snapshotImage: true,
        );

  final String? description;

  final int? seq;

  final int? bytes;

  String get name => baseName(path);
  ArtifactKind get kind => artifactKindOf(path);
  String get mimeType => mimeTypeOf(path);
  bool get delivered => origin == ArtifactOrigin.delivered;

  bool get inPhoneDownloads => path.startsWith('$phoneStorageGuestPath/Download/');

  String get typeLabel {
    final ext = _extension(path).toUpperCase();
    final label = kind.label;
    if (ext.isEmpty) return label;
    if (label == ext || kind == ArtifactKind.other) return ext;
    return '$label · $ext';
  }
}

class TurnArtifacts {
  const TurnArtifacts({required this.turn, required this.endSeq, required this.files});

  final int turn;

  final int endSeq;

  final List<Artifact> files;

  bool get delivered => files.isNotEmpty && files.first.delivered;
}

class PhoneOutput {
  const PhoneOutput({required this.path, required this.modified, this.bytes});

  final String path;
  final DateTime modified;
  final int? bytes;
}

final _linkTarget = RegExp(r'\]\(\s*(?:<([^>\n]+)>|([^)\s]+))');
final _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');
final _drive = RegExp(r'^[A-Za-z]:[\\/]');

String? resolveWorkspaceLink(String url, {String? baseDir}) {
  var target = url.trim();
  final bracketed = target.startsWith('<') && target.endsWith('>');
  if (bracketed) target = target.substring(1, target.length - 1).trim();
  if (target.toLowerCase().startsWith('sandbox:')) {
    final value = 'sandbox:${target.substring(8).split(RegExp('[?#]')).first}';
    // Preserve the scheme until the session host checks this reply's file grant.
    return isSandboxLink(value) && _sandboxName(value) != null ? value : null;
  }
  if (_drive.hasMatch(target)) return _drivePath(target, decode: !bracketed, cwd: baseDir);
  if (target.isEmpty || target.startsWith('#') || target.startsWith('?') || target.startsWith('//')) return null;
  final uri = Uri.tryParse(target);
  if (uri == null) return null;
  if (uri.hasScheme) {
    if (uri.scheme.toLowerCase() != 'file' ||
        (uri.host.isNotEmpty && uri.host.toLowerCase() != 'localhost') ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort) {
      return null;
    }
  } else if (uri.hasAuthority) {
    return null;
  }
  final String path;
  try {
    path = Uri.decodeComponent(uri.path);
  } on FormatException {
    return null;
  }
  if (path.isEmpty || _scheme.hasMatch(path)) return null;
  if (!path.startsWith('/') && baseDir != null && baseDir.isNotEmpty && !baseDir.startsWith('/')) {
    return '$baseDir/$path';
  }
  return resolveSessionPath(path, cwd: baseDir);
}

String? _drivePath(String target, {required bool decode, String? cwd}) {
  final cut = target.indexOf(RegExp('[?#]'));
  if (cut >= 0) target = target.substring(0, cut);
  if (decode) {
    try {
      target = Uri.decodeFull(target);
    } on ArgumentError catch (_) {
    } on FormatException {
      return null;
    }
  }
  return resolveSessionPath(target, cwd: cwd);
}

final _code = RegExp(r'^ {0,3}(`{3,}|~{3,})[\s\S]*?(?:^ {0,3}\1|(?![\s\S]))|`[^`\n]*`', multiLine: true);

List<String> linkedPaths(String text, {String? cwd}) {
  if (!text.contains('](')) return [];
  final out = <String>{};
  for (final match in _linkTarget.allMatches(text.replaceAll(_code, ' '))) {
    final target = (match.group(1) ?? match.group(2) ?? '').trim();
    final path = _drive.hasMatch(target)
        ? _drivePath(target, decode: match.group(1) == null, cwd: cwd)
        : resolveWorkspaceLink(target, baseDir: cwd);
    if (path != null) out.add(path);
  }
  return out.toList();
}

class _TurnScan {
  final calls = <String, ToolCallEvent>{};
  final results = <ToolResultEvent>[];
  final written = <(String, int)>[];
  String? reply;

  bool names(String name) =>
      calls.values.any((c) => c.arguments.contains(name)) || results.any((r) => r.message.text.contains(name));
}

List<TurnArtifacts> deriveArtifacts({
  required Iterable<SessionLogEvent> events,
  required List<TurnTrace> turns,
  String? cwd,
  List<PhoneOutput> phoneOutputs = const [],
}) {
  final finished = <int, TurnTrace>{
    for (final trace in turns)
      if (!trace.running && trace.endSeq != null) trace.turn: trace,
  };
  if (finished.isEmpty) return const [];
  final scans = <int, _TurnScan>{};
  for (final event in events) {
    switch (event) {
      case ToolCallEvent(:final turn, :final callId):
        if (!finished.containsKey(turn)) break;
        final scan = scans[turn] ??= _TurnScan();
        scan.calls[callId] = event;
      case ToolResultEvent(:final turn):
        if (!finished.containsKey(turn) || event.isError) break;
        final scan = scans[turn] ??= _TurnScan();
        scan.results.add(event);
        final call = scan.calls[event.callId];
        if (call == null) break;
        final created = _createdPath(call, event.meta, cwd);
        if (created != null) scan.written.add((created, event.seq));
      case AssistantMessageEvent(:final turn, :final message):
        if (!finished.containsKey(turn)) break;
        final text = message.text;
        if (text.trim().isNotEmpty) {
          (scans[turn] ??= _TurnScan()).reply = text;
        }
      default:
        break;
    }
  }
  final delivered = presentedByTurn(events);
  final outputs = [...phoneOutputs]..sort((a, b) => a.modified.compareTo(b.modified));

  final out = <TurnArtifacts>[];
  for (final trace in finished.values) {
    final turn = trace.turn;
    final files = <String, Artifact>{};
    final declared = delivered[turn];
    if (declared != null) {
      for (final file in declared) {
        final path = resolveSessionPath(file.path, cwd: cwd);
        files[path] = Artifact(
          path: path,
          origin: ArtifactOrigin.delivered,
          turn: turn,
          description: file.description?.trim().isEmpty ?? true ? null : file.description!.trim(),
          seq: file.seq,
        );
      }
    } else {
      final scan = scans[turn];
      if (scan != null) {
        for (final (path, seq) in scan.written) {
          if (!isArtifactPath(path)) continue;
          files.putIfAbsent(path, () => Artifact(path: path, origin: ArtifactOrigin.written, turn: turn, seq: seq));
        }
        final reply = scan.reply;
        if (reply != null) {
          for (final path in linkedPaths(reply, cwd: cwd)) {
            if (!isArtifactPath(path) || !scan.names(baseName(path))) {
              continue;
            }
            files.putIfAbsent(path, () => Artifact(path: path, origin: ArtifactOrigin.linked, turn: turn));
          }
        }
      }
      final from = trace.start.subtract(const Duration(seconds: 1));
      final to = (trace.end ?? trace.start).add(const Duration(seconds: 2));
      for (final output in outputs) {
        if (output.modified.isBefore(from) || output.modified.isAfter(to)) {
          continue;
        }
        files.putIfAbsent(
          output.path,
          () => Artifact(path: output.path, origin: ArtifactOrigin.phoneOutput, turn: turn, bytes: output.bytes),
        );
      }
    }
    if (files.isEmpty) continue;
    out.add(TurnArtifacts(turn: turn, endSeq: trace.endSeq!, files: List.unmodifiable(files.values)));
  }
  out.sort((a, b) => a.endSeq.compareTo(b.endSeq));
  return List.unmodifiable(out);
}

class SessionArtifactsCache {
  var _turns = <TurnTrace, ({List<SessionLogEvent> events, TurnArtifacts? artifacts})>{};
  String? _cwd;
  List<PhoneOutput>? _outputs;

  SessionLogView? _logView;
  int _logEpoch = -1;
  int? _lastSeq;
  final Map<int, List<SessionLogEvent>> _eventsByTurn = {};
  List<TurnTrace> _lastFinished = const [];
  List<TurnArtifacts> _lastResult = const [];

  static int? _artifactTurn(SessionLogEvent event) => switch (event) {
    ToolCallEvent(:final turn) || ToolResultEvent(:final turn) || AssistantMessageEvent(:final turn) => turn,
    _ when event.type == presentedEventType => switch (event.data['turn']) {
      final int turn => turn,
      final num turn when turn.isFinite && turn == turn.roundToDouble() => turn.toInt(),
      _ => null,
    },
    _ => null,
  };

  List<TurnArtifacts> derive({
    required Iterable<SessionLogEvent> events,
    required List<TurnTrace> turns,
    String? cwd,
    List<PhoneOutput> phoneOutputs = const [],
  }) {
    final configChanged = _cwd != cwd || !identical(_outputs, phoneOutputs);
    if (configChanged) {
      _turns.clear();
      _lastFinished = const [];
      _lastResult = const [];
    }
    _cwd = cwd;
    _outputs = phoneOutputs;

    if (events is SessionLogView) {
      return _deriveIncremental(events, turns, cwd: cwd, phoneOutputs: phoneOutputs, configChanged: configChanged);
    }

    _logView = null;
    _logEpoch = -1;
    _lastSeq = null;
    _eventsByTurn.clear();
    _lastFinished = const [];
    _lastResult = const [];

    final finished = <int, TurnTrace>{
      for (final trace in turns)
        if (!trace.running && trace.endSeq != null) trace.turn: trace,
    };
    if (finished.isEmpty) {
      _turns.clear();
      return const [];
    }
    final byTurn = {for (final turn in finished.keys) turn: <SessionLogEvent>[]};
    for (final event in events) {
      final turn = _artifactTurn(event);
      if (turn != null) byTurn[turn]?.add(event);
    }
    return _finishDerive(finished, byTurn, cwd: cwd, phoneOutputs: phoneOutputs, verifyEvents: true);
  }

  List<TurnArtifacts> _deriveIncremental(
    SessionLogView events,
    List<TurnTrace> turns, {
    required String? cwd,
    required List<PhoneOutput> phoneOutputs,
    required bool configChanged,
  }) {
    final reset = !identical(_logView, events) || _logEpoch != events.epoch;
    Set<int>? touchedTurns;
    if (reset) {
      _eventsByTurn.clear();
      _lastSeq = null;
      for (final event in events) {
        _lastSeq = event.seq;
        final turn = _artifactTurn(event);
        if (turn != null) (_eventsByTurn[turn] ??= []).add(event);
      }
      _logView = events;
      _logEpoch = events.epoch;
    } else {
      final tail = _lastSeq == null ? events : events.eventsAfter(_lastSeq!);
      for (final event in tail) {
        _lastSeq = event.seq;
        final turn = _artifactTurn(event);
        if (turn != null) {
          (_eventsByTurn[turn] ??= []).add(event);
          (touchedTurns ??= <int>{}).add(turn);
        }
      }
      if (!configChanged) {
        var same = true;
        var fi = 0;
        for (final trace in turns) {
          if (trace.running || trace.endSeq == null) continue;
          if (fi >= _lastFinished.length ||
              !identical(_lastFinished[fi], trace) ||
              (touchedTurns != null && touchedTurns.contains(trace.turn))) {
            same = false;
            break;
          }
          fi++;
        }
        if (same && fi == _lastFinished.length) return _lastResult;
      }
    }

    final finished = <int, TurnTrace>{
      for (final trace in turns)
        if (!trace.running && trace.endSeq != null) trace.turn: trace,
    };
    if (finished.isEmpty) {
      _turns.clear();
      _lastFinished = const [];
      return _lastResult = const [];
    }
    final result = _finishDerive(
      finished,
      _eventsByTurn,
      cwd: cwd,
      phoneOutputs: phoneOutputs,
      verifyEvents: reset,
      touchedTurns: touchedTurns,
    );
    _lastFinished = List<TurnTrace>.of(finished.values, growable: false);
    return _lastResult = result;
  }

  List<TurnArtifacts> _finishDerive(
    Map<int, TurnTrace> finished,
    Map<int, List<SessionLogEvent>> byTurn, {
    required String? cwd,
    required List<PhoneOutput> phoneOutputs,
    required bool verifyEvents,
    Set<int>? touchedTurns,
  }) {
    final next = <TurnTrace, ({List<SessionLogEvent> events, TurnArtifacts? artifacts})>{};
    final missing = <TurnTrace>[];
    for (final trace in finished.values) {
      final cached = _turns[trace];
      final turnEvents = byTurn[trace.turn] ?? const <SessionLogEvent>[];
      final reusable =
          cached != null &&
          (verifyEvents
              ? listEquals(cached.events, turnEvents)
              : (touchedTurns == null || !touchedTurns.contains(trace.turn)));
      if (reusable) {
        next[trace] = cached;
      } else {
        missing.add(trace);
      }
    }
    if (missing.isNotEmpty) {
      final derived = {
        for (final group in deriveArtifacts(
          events: missing.expand((trace) => byTurn[trace.turn] ?? const <SessionLogEvent>[]),
          turns: missing,
          cwd: cwd,
          phoneOutputs: phoneOutputs,
        ))
          group.turn: group,
      };
      for (final trace in missing) {
        final turnEvents = byTurn[trace.turn];
        next[trace] = (
          events: turnEvents == null || turnEvents.isEmpty
              ? const <SessionLogEvent>[]
              : List<SessionLogEvent>.of(turnEvents, growable: false),
          artifacts: derived[trace.turn],
        );
      }
    }
    _turns = next;
    final out = <TurnArtifacts>[for (final trace in finished.values) ?next[trace]!.artifacts]
      ..sort((a, b) => a.endSeq.compareTo(b.endSeq));
    return List.unmodifiable(out);
  }
}

String? _createdPath(ToolCallEvent call, Object? meta, String? cwd) {
  Map<String, Object?>? args;
  switch (call.name) {
    case 'write':
      if (meta is! Map || meta['operation'] != 'create') return null;
    case 'str_replace_editor':
      args = call.decodedArguments;
      if (args?['command'] != 'create') return null;
    default:
      return null;
  }
  final recorded = meta is Map ? meta['path'] : null;
  if (recorded is String && recorded.startsWith('/')) {
    return resolveSessionPath(recorded);
  }
  args ??= call.decodedArguments;
  final argument = args?['file_path'] ?? args?['path'];
  if (argument is! String || argument.trim().isEmpty) return null;
  return resolveSessionPath(argument, cwd: cwd);
}


class FilesChannel {
  const FilesChannel([this.channel = const MethodChannel('dsh/files')]);

  final MethodChannel channel;

  Future<String?> resolveGuest(String path) => channel.invokeMethod<String>('resolveGuest', {'path': path});

  Future<List<PhoneOutput>> listOutputs({int depth = 3}) async {
    final raw = await channel.invokeListMethod<Object?>('listOutputs', {'depth': depth}) ?? const [];
    return [
      for (final entry in raw)
        if (entry is Map && entry['path'] is String)
          PhoneOutput(
            path: entry['path'] as String,
            bytes: (entry['bytes'] as num?)?.toInt(),
            modified: DateTime.fromMillisecondsSinceEpoch((entry['modified'] as num?)?.toInt() ?? 0),
          ),
    ];
  }

  Future<void> open(String hostPath, {required String name, required String mime, bool chooser = false}) =>
      channel.invokeMethod<void>('open', {'path': hostPath, 'name': name, 'mime': mime, 'chooser': chooser});

  Future<String> saveToDownloads(String hostPath, {required String name, required String mime}) async =>
      await channel.invokeMethod<String>('saveToDownloads', {'path': hostPath, 'name': name, 'mime': mime}) ??
      'Download/PUA/$name';

  Future<List<({int width, int height})>> pdfInfo(String hostPath) async {
    final raw = await channel.invokeListMethod<Object?>('pdfInfo', {'path': hostPath}) ?? const [];
    return [
      for (final page in raw)
        if (page is Map) (width: (page['width'] as num?)?.toInt() ?? 1, height: (page['height'] as num?)?.toInt() ?? 1),
    ];
  }

  Future<Uint8List> pdfPage(String hostPath, int page, int width) async =>
      await channel.invokeMethod<Uint8List>('pdfPage', {'path': hostPath, 'page': page, 'width': width}) ??
      Uint8List(0);

  Future<void> pdfClose() => channel.invokeMethod<void>('pdfClose');
}

final filesChannelProvider = Provider<FilesChannel>((ref) => const FilesChannel());

bool savedInChosenPlace(String where) => where.contains('://');

bool saveWindowDismissed(Object error) => error is PlatformException && error.code == 'cancelled';

class PhoneOutputsController extends Notifier<List<PhoneOutput>> {
  bool _enabled = false;

  @override
  List<PhoneOutput> build() {
    final local = ref.watch(activeConnectionProvider.select((c) => c.value?.isLocal ?? false));
    final storage = ref.watch(settingsProvider.select((s) => s.phoneStorage));
    _enabled = local && (storage || LocalPaths.noGuest);
    if (_enabled) unawaited(refresh());
    return const [];
  }

  Future<void> refresh() async {
    if (!_enabled) return;
    try {
      final files = await ref.read(filesChannelProvider).listOutputs();
      if (!ref.mounted || !_enabled) return;
      if (_same(files, state)) return;
      state = List.unmodifiable(files);
    } catch (_) {}
  }

  static bool _same(List<PhoneOutput> a, List<PhoneOutput> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].path != b[i].path || a[i].modified != b[i].modified || a[i].bytes != b[i].bytes) {
        return false;
      }
    }
    return true;
  }
}

final phoneOutputsProvider = NotifierProvider<PhoneOutputsController, List<PhoneOutput>>(PhoneOutputsController.new);

final _sessionArtifactsCacheProvider = Provider.autoDispose.family<SessionArtifactsCache, String>(
  (ref, sessionId) => SessionArtifactsCache(),
);

final sessionArtifactsProvider = Provider.autoDispose.family<List<TurnArtifacts>, String>((ref, sessionId) {
  if (sessionId.startsWith(agentWorkspacePrefix)) {
    final workspace = ref.watch(agentWorkspaceProvider(sessionId));
    if (workspace == null) return const [];
    final timeline = ref.watch(sessionTimelineProvider(sessionId));
    return _linkedArtifacts(timeline, workspace.root);
  }
  final turns = ref.watch(chatProvider(sessionId).select((s) => s.turns));
  ref.listen(chatProvider(sessionId).select((s) => s.running), (was, running) {
    if (was == true && !running) {
      unawaited(ref.read(phoneOutputsProvider.notifier).refresh());
    }
  });
  final outputs = ref.watch(phoneOutputsProvider);
  final chat = ref.read(chatProvider(sessionId).notifier);
  return ref
      .watch(_sessionArtifactsCacheProvider(sessionId))
      .derive(events: chat.events, turns: turns, cwd: chat.header?.cwd, phoneOutputs: outputs);
});

List<TurnArtifacts> _linkedArtifacts(SessionTimeline timeline, String root) {
  final groups = <TurnArtifacts>[];
  final replies = timeline.items.whereType<AssistantChatItem>().iterator;
  var hasReply = replies.moveNext();
  final prefix = root.endsWith('/') ? root : '$root/';
  for (final turn in timeline.turns) {
    final end = turn.endSeq;
    if (end == null) continue;
    final paths = <String>{};
    while (hasReply) {
      final reply = replies.current;
      final seq = reply.seq;
      if (seq != null && seq > end) break;
      if (seq != null && seq >= turn.startSeq) {
        paths.addAll(
          linkedPaths(
            reply.text,
            cwd: root,
          ).where((path) => (path.startsWith(prefix) || isSandboxLink(path)) && isArtifactPath(path)),
        );
      }
      hasReply = replies.moveNext();
    }
    if (paths.isNotEmpty) {
      groups.add(
        TurnArtifacts(
          turn: turn.turn,
          endSeq: end,
          files: [for (final path in paths) Artifact(path: path, turn: turn.turn, origin: ArtifactOrigin.linked)],
        ),
      );
    }
  }
  return groups;
}
