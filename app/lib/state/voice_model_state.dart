import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../diagnostics/diagnostics_channel.dart';
import '../share_code/guest_fs.dart';
import '../voice/voice_model_assets.dart';
import '../voice/voice_model_download.dart';
import 'connection_state.dart';

enum VoiceModelStatus {
  waiting,

  unsupported,

  absent,

  downloading,

  preparing,
  ready,
  failed,
}

enum VoiceModelFailure { network, timeout, certificate, server, integrity, storage, engine, unknown }

@immutable
class VoiceModelState {
  const VoiceModelState({
    this.status = VoiceModelStatus.waiting,
    this.doneBytes = 0,
    this.totalBytes = voiceModelDefaultBytes,
    this.failure,
    this.neededBytes,
    this.wanted = false,
  });

  final VoiceModelStatus status;

  final int doneBytes;
  final int totalBytes;

  final VoiceModelFailure? failure;

  final int? neededBytes;

  final bool wanted;

  bool get busy => status == VoiceModelStatus.downloading || status == VoiceModelStatus.preparing;

  double? get fraction => totalBytes <= 0 ? null : (doneBytes / totalBytes).clamp(0.0, 1.0);

  VoiceModelState copyWith({
    VoiceModelStatus? status,
    int? doneBytes,
    int? totalBytes,
    VoiceModelFailure? failure,
    bool clearFailure = false,
    int? neededBytes,
    bool? wanted,
  }) => VoiceModelState(
    status: status ?? this.status,
    doneBytes: doneBytes ?? this.doneBytes,
    totalBytes: totalBytes ?? this.totalBytes,
    failure: clearFailure ? null : (failure ?? this.failure),
    neededBytes: clearFailure ? null : (neededBytes ?? this.neededBytes),
    wanted: wanted ?? this.wanted,
  );
}

const voiceModelDefaultBytes = 239233841 + 315894 + 1807522;

const voiceModelSpareBytes = 100 * 1024 * 1024;


enum VoiceModelEventKind { started, ready, failed }

class VoiceModelEvent {
  const VoiceModelEvent(
    this.kind, {
    this.bytes = 0,
    this.resumed = false,
    this.failure,
    this.neededBytes,
    this.again = false,
  });
  final VoiceModelEventKind kind;

  final int bytes;

  final bool resumed;
  final VoiceModelFailure? failure;
  final int? neededBytes;

  final bool again;
}

class VoiceDownloadRun {
  const VoiceDownloadRun({required this.progress, required this.done, required this.cancel});
  final Stream<int> progress;
  final Future<void> done;
  final void Function() cancel;
}

abstract class VoiceModelPlatform {
  Future<VoiceModelFiles?> files();
  Future<int?> freeBytes();

  Future<bool> metered();
  Future<VoiceDownloadRun> download(List<VoiceDownloadJob> jobs);

  Future<void> notice(String? text, {int? progress});
}

class DeviceVoiceModelPlatform implements VoiceModelPlatform {
  static const _runtime = MethodChannel('dsh/runtime');

  @override
  Future<VoiceModelFiles?> files() async {
    final fs = await GuestFs.local();
    return fs == null ? null : VoiceModelFiles(fs.root);
  }

  @override
  Future<int?> freeBytes() async {
    final mb = (await const DiagnosticsChannel().info()).device['freeStorageMb'];
    return mb is int ? mb * 1024 * 1024 : null;
  }

  @override
  Future<bool> metered() async {
    try {
      final kinds = await Connectivity().checkConnectivity();
      return kinds.contains(ConnectivityResult.mobile) &&
          !kinds.contains(ConnectivityResult.wifi) &&
          !kinds.contains(ConnectivityResult.ethernet);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<VoiceDownloadRun> download(List<VoiceDownloadJob> jobs) async {
    final task = await VoiceDownloadTask.start(jobs);
    return VoiceDownloadRun(progress: task.progress, done: task.done, cancel: task.cancel);
  }

  @override
  Future<void> notice(String? text, {int? progress}) async {
    try {
      await _runtime.invokeMethod<void>('voiceModelLine', {'text': text, 'progress': progress});
    } on MissingPluginException catch (_) {} on PlatformException catch (_) {}
  }
}

final voiceModelPlatformProvider = Provider<VoiceModelPlatform>((ref) => DeviceVoiceModelPlatform());

class VoiceModelNoticeText {
  const VoiceModelNoticeText({required this.downloading, required this.preparing, required this.ready, required this.failed});
  final String Function(int percent) downloading;
  final String preparing;
  final String ready;
  final String failed;
}

class _NoticeGate {
  _NoticeGate(this._post);

  final void Function(String? text, int? progress) _post;

  (String?, int?)? _shown;
  (String?, int?)? _next;
  Timer? _window;

  void add(String? text, int? progress) {
    final line = (text, progress);
    if (_window != null) {
      _next = line;
    } else if (line != _shown) {
      _send(line);
    }
  }

  void _send((String?, int?) line) {
    _shown = line;
    _post(line.$1, line.$2);
    final every = VoiceModelController.noticeEvery;
    if (every > Duration.zero) _window = Timer(every, _flush);
  }

  void _flush() {
    _window = null;
    final line = _next;
    _next = null;
    if (line != null && line != _shown) _send(line);
  }

  void dispose() {
    _window?.cancel();
    _window = null;
  }
}

class VoiceModelController extends Notifier<VoiceModelState> {
  static const onboardingKey = 'onboarding_wants_voice';

  static const onboardingHandledKey = 'voice_model_onboarding_handled';

  static const wantedKey = 'voice_model_wanted';

  @visibleForTesting
  static Duration pollEvery = const Duration(milliseconds: 700);

  @visibleForTesting
  static Duration stall = const Duration(seconds: 60);

  @visibleForTesting
  static Duration noticeEvery = const Duration(milliseconds: 500);

  final _events = StreamController<VoiceModelEvent>.broadcast();
  Stream<VoiceModelEvent> get events => _events.stream;

  VoiceModelNoticeText? noticeText;

  DshClient? _client;
  int _run = 0;
  VoiceDownloadRun? _download;

  final _writers = <Completer<void>>{};

  @visibleForTesting
  static Duration downloadStopWait = const Duration(seconds: 10);

  Timer? _poll;
  bool _cancelled = false;
  bool _foreground = true;

  bool _replacing = false;
  VoiceModelState _kept = const VoiceModelState();

  Future<void>? _running;
  int _runningId = 0;
  bool _inPrepare = false;
  late final _gate = _NoticeGate((text, progress) => unawaited(_platform.notice(text, progress: progress)));
  late Future<void> _loaded;

  VoiceModelPlatform get _platform => ref.read(voiceModelPlatformProvider);

  @override
  VoiceModelState build() {
    ref.onDispose(() {
      _run++;
      _poll?.cancel();
      _download?.cancel();
      _gate.dispose();
      unawaited(_events.close());
    });
    ref.listen(localConnectionProvider, (_, next) => _connected(next.value?.client), fireImmediately: false);
    _loaded = _load();
    scheduleMicrotask(() => _connected(ref.read(localConnectionProvider).value?.client));
    return const VoiceModelState();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var wanted = prefs.getBool(wantedKey) ?? false;
      if (prefs.getBool(onboardingKey) == true && prefs.getBool(onboardingHandledKey) != true) {
        await prefs.setBool(onboardingHandledKey, true);
        await prefs.setBool(wantedKey, true);
        wanted = true;
      }
      if (ref.mounted && wanted != state.wanted) state = state.copyWith(wanted: wanted);
    } catch (_) {
    }
    await _dropStaging();
  }

  Future<void> _setWanted(bool wanted) async {
    if (ref.mounted) state = state.copyWith(wanted: wanted);
    try {
      await (await SharedPreferences.getInstance()).setBool(wantedKey, wanted);
    } catch (_) {}
  }

  void _connected(DshClient? client) {
    if (!ref.mounted || identical(client, _client)) return;
    if (_inPrepare || (_poll?.isActive ?? false)) _run++;
    _client = client;
    if (client == null) {
      _poll?.cancel();
      if (_download == null) state = state.copyWith(status: VoiceModelStatus.waiting);
      return;
    }
    unawaited(refresh());
  }

  Future<void> refresh() async {
    await _loaded;
    final client = _client;
    if (!ref.mounted) return;
    if (client == null) {
      if (!state.busy) state = state.copyWith(status: VoiceModelStatus.waiting);
      return;
    }
    if (_owned) return;
    final files = await _platform.files();
    final assets = files?.assets();
    if (!ref.mounted || !identical(client, _client)) return;
    if (files == null || assets == null) {
      state = state.copyWith(status: VoiceModelStatus.unsupported);
      return;
    }
    final total = _total(assets);
    SpeechProviderView? provider;
    try {
      provider = await _provider(client);
    } catch (_) {
      provider = null;
    }
    if (!ref.mounted || !identical(client, _client) || _owned) return;
    final present = files.presentBytes(assets);
    if (provider != null && provider.usable) {
      _settledReady(total);
      return;
    }
    if (provider != null && _preparing(provider.phase)) {
      _show(provider, files, assets);
      _follow(client, ++_run, files, assets, announce: false);
      return;
    }
    final failed = state.status == VoiceModelStatus.failed;
    state = state.copyWith(
      status: failed ? VoiceModelStatus.failed : VoiceModelStatus.absent,
      doneBytes: present,
      totalBytes: total,
    );
    if (state.wanted && !_cancelled && !failed) unawaited(_start(announce: true));
  }

  Future<void> download() async {
    await _loaded;
    _cancelled = false;
    await _setWanted(true);
    if (_client == null) {
      if (ref.mounted) state = state.copyWith(status: VoiceModelStatus.waiting, clearFailure: true);
      return;
    }
    await _start(announce: true);
  }

  Future<bool> metered() => _platform.metered();

  bool get downloadStopping => _writers.any((w) => !w.isCompleted);

  Future<void> cancel() async {
    final replacing = _replacing;
    _replacing = false;
    _cancelled = true;
    final run = ++_run;
    _poll?.cancel();
    _download?.cancel();
    _download = null;
    final writing = [
      for (final w in _writers)
        if (!w.isCompleted) w.future,
    ];
    await _setWanted(false);
    final client = _client;
    if (client != null && !replacing) {
      try {
        await client.cancelSpeechPreparation(voiceModelProviderId, timeout: const Duration(seconds: 20));
      } catch (_) {}
    }
    if (writing.isNotEmpty) {
      await Future.wait(writing).timeout(downloadStopWait, onTimeout: () => const <void>[]);
    }
    if (replacing && !downloadStopping) await _dropStaging();
    if (!_alive(run)) return;
    _line(null);
    state = replacing
        ? _kept.copyWith(wanted: false)
        : state.copyWith(status: _client == null ? VoiceModelStatus.waiting : VoiceModelStatus.absent, clearFailure: true);
    unawaited(refresh());
  }

  Future<bool> delete() async {
    await cancel();
    if (downloadStopping) return false;
    final client = _client;
    if (client != null) {
      try {
        final result = await client.setBundleEnabled(voiceInputBundle, false);
        if (result.application != PluginApplication.applied) return false;
      } catch (_) {
        return false;
      }
    }
    var ok = true;
    try {
      await (await _platform.files())?.delete();
    } catch (_) {
      ok = false;
    }
    if (ref.mounted) {
      state = state.copyWith(status: VoiceModelStatus.absent, doneBytes: 0, clearFailure: true);
      unawaited(refresh());
    }
    return ok;
  }

  Future<void> redownload() async {
    await _loaded;
    if (!ref.mounted) return;
    final files = await _platform.files();
    final assets = files?.assets();
    if (!ref.mounted) return;
    if (_client == null ||
        files == null ||
        assets == null ||
        !files.complete(assets) ||
        assets.any((a) => a.mirrors.isEmpty)) {
      if (!await delete()) return;
      await download();
      return;
    }
    _cancelled = false;
    await _exclusive((run) => _replaceRun(run, files, assets));
  }

  void setForeground(bool foreground) {
    _foreground = foreground;
    if (foreground && !state.busy) _line(null);
    if (foreground) unawaited(refresh());
  }


  bool get _owned => (_running != null && _runningId == _run) || _download != null || (_poll?.isActive ?? false);

  Future<void> _start({required bool announce}) => _exclusive((run) => _startRun(run, announce: announce));

  Future<void> _exclusive(Future<void> Function(int run) body) async {
    if (_client == null) return;
    if (_running case final running?) {
      if (_runningId == _run) return;
      await running;
      if (_running != null || _client == null) return;
    }
    if (_download != null || (_poll?.isActive ?? false)) return;
    final run = ++_run;
    _runningId = run;
    final future = body(run);
    _running = future;
    try {
      await future;
    } finally {
      if (identical(_running, future)) _running = null;
    }
  }

  Future<void> _startRun(int run, {required bool announce}) async {
    _poll?.cancel();
    state = state.copyWith(status: VoiceModelStatus.downloading, clearFailure: true);
    final files = await _platform.files();
    final assets = files?.assets();
    if (!_alive(run)) return;
    if (files == null || assets == null) {
      state = state.copyWith(status: VoiceModelStatus.unsupported);
      return;
    }
    final total = _total(assets);
    final present = files.presentBytes(assets);
    state = state.copyWith(doneBytes: present, totalBytes: total);
    _notice(VoiceModelStatus.downloading);

    final missing = total - present;
    if (missing > 0) {
      final free = await _platform.freeBytes();
      if (!_alive(run)) return;
      if (free != null && free < missing + voiceModelSpareBytes) {
        _fail(VoiceModelFailure.storage, neededBytes: missing + voiceModelSpareBytes);
        return;
      }
      if (announce) _events.add(VoiceModelEvent(VoiceModelEventKind.started, bytes: missing, resumed: present > 0));
    }
    if (!files.complete(assets) && assets.every((a) => a.mirrors.isNotEmpty)) {
      final failure = await _fetch(run, [
        for (final a in assets)
          VoiceDownloadJob(urls: a.mirrors, path: files.host(a.guestPath).path, bytes: a.bytes, sha256: a.sha256),
      ]);
      if (!_alive(run)) return;
      if (failure == VoiceModelFailure.storage) {
        _fail(VoiceModelFailure.storage, neededBytes: missing + voiceModelSpareBytes);
        return;
      }
    }
    final client = _client;
    if (client == null) {
      state = state.copyWith(status: VoiceModelStatus.waiting, doneBytes: files.presentBytes(assets));
      return;
    }
    _inPrepare = true;
    try {
      await _prepare(run, client, files, assets);
    } finally {
      _inPrepare = false;
    }
  }

  Future<void> _replaceRun(int run, VoiceModelFiles files, List<VoiceModelAsset> assets) async {
    final total = _total(assets);
    _kept = state;
    _replacing = true;
    try {
      state = state.copyWith(status: VoiceModelStatus.downloading, doneBytes: 0, totalBytes: total, clearFailure: true);
      _notice(VoiceModelStatus.downloading);
      if (!await _writersStopped()) {
        if (_alive(run)) _keep(VoiceModelFailure.unknown);
        return;
      }
      if (!_alive(run)) return;
      await _dropStaging();
      final free = await _platform.freeBytes();
      if (!_alive(run)) return;
      if (free != null && free < total + voiceModelSpareBytes) {
        _keep(VoiceModelFailure.storage, neededBytes: total + voiceModelSpareBytes);
        return;
      }
      _events.add(VoiceModelEvent(VoiceModelEventKind.started, bytes: total));
      final failure = await _fetch(run, [
        for (final a in assets)
          VoiceDownloadJob(urls: a.mirrors, path: files.staged(a).path, bytes: a.bytes, sha256: a.sha256),
      ]);
      if (!_alive(run)) return;
      if (failure != null) {
        if (!downloadStopping) await _dropStaging();
        if (_alive(run)) _keep(failure);
        return;
      }
      try {
        await files.promoteStaged(assets);
      } catch (_) {
        if (!downloadStopping) await _dropStaging();
        if (_alive(run)) _keep(VoiceModelFailure.unknown);
        return;
      }
      _replacing = false;
      if (!_alive(run)) return;
      final client = _client;
      if (client == null) {
        state = state.copyWith(status: VoiceModelStatus.waiting, doneBytes: total);
        return;
      }
      _inPrepare = true;
      try {
        await _prepare(run, client, files, assets);
      } finally {
        _inPrepare = false;
      }
    } finally {
      _replacing = false;
    }
  }

  void _keep(VoiceModelFailure failure, {int? neededBytes}) {
    if (!ref.mounted) return;
    state = _kept.copyWith(wanted: false);
    _events.add(VoiceModelEvent(VoiceModelEventKind.failed, failure: failure, neededBytes: neededBytes, again: true));
    final text = noticeText;
    _line(_foreground || text == null ? null : text.failed);
  }

  Future<bool> _writersStopped() async {
    final writing = [
      for (final w in _writers)
        if (!w.isCompleted) w.future,
    ];
    if (writing.isNotEmpty) {
      await Future.wait(writing).timeout(downloadStopWait, onTimeout: () => const <void>[]);
    }
    return !downloadStopping;
  }

  Future<void> _dropStaging() async {
    try {
      await (await _platform.files())?.clearStaging();
    } catch (_) {}
  }

  Future<VoiceModelFailure?> _fetch(int run, List<VoiceDownloadJob> jobs) async {
    final writer = Completer<void>();
    _writers.add(writer);
    unawaited(writer.future.whenComplete(() => _writers.remove(writer)));
    final VoiceDownloadRun download;
    try {
      download = await _platform.download(jobs);
    } catch (_) {
      writer.complete();
      return VoiceModelFailure.unknown;
    }
    unawaited(download.done.then((_) {}, onError: (Object _) {}).whenComplete(writer.complete));
    if (!_alive(run)) {
      download.cancel();
      return null;
    }
    _download = download;
    final sub = download.progress.listen((done) {
      if (!_alive(run)) return;
      state = state.copyWith(doneBytes: done);
      _notice(VoiceModelStatus.downloading);
    });
    try {
      await download.done;
      return null;
    } on VoiceDownloadException catch (e) {
      return switch (e.kind) {
        VoiceDownloadError.storage => VoiceModelFailure.storage,
        VoiceDownloadError.cancelled => VoiceModelFailure.unknown,
        _ => VoiceModelFailure.network,
      };
    } catch (_) {
      return VoiceModelFailure.unknown;
    } finally {
      await sub.cancel();
      if (identical(_download, download)) _download = null;
    }
  }

  Future<void> _prepare(int run, DshClient client, VoiceModelFiles files, List<VoiceModelAsset> assets) async {
    if (!_current(run, client)) return;
    try {
      final bundles = await client.listBundles();
      if (!_current(run, client)) return;
      final bundle = bundles.where((b) => b.name == voiceInputBundle).firstOrNull;
      if (bundle == null) {
        state = state.copyWith(status: VoiceModelStatus.unsupported);
        return;
      }
      if (!bundle.enabled) {
        final result = await client.setBundleEnabled(voiceInputBundle, true);
        if (!_current(run, client)) return;
        if (result.application != PluginApplication.applied) {
          _fail(VoiceModelFailure.engine);
          return;
        }
      }
      SpeechProviderView? provider;
      for (var i = 0; i < 20 && provider == null; i++) {
        provider = await _provider(client);
        if (provider == null) await Future<void>.delayed(pollEvery);
        if (!_current(run, client)) return;
      }
      if (provider == null) {
        _fail(VoiceModelFailure.engine);
        return;
      }
      if (provider.usable) {
        await _finish(run, client, assets);
        return;
      }
      if (!_preparing(provider.phase)) await client.prepareSpeech(voiceModelProviderId);
    } catch (_) {
      if (_current(run, client)) _fail(VoiceModelFailure.engine);
      return;
    }
    if (!_current(run, client)) return;
    state = state.copyWith(status: VoiceModelStatus.preparing);
    _notice(VoiceModelStatus.preparing);
    _follow(client, run, files, assets, announce: true);
  }

  void _follow(DshClient client, int run, VoiceModelFiles files, List<VoiceModelAsset> assets, {required bool announce}) {
    _poll?.cancel();
    var misses = 0;
    var busy = false;
    var lastBytes = -1;
    var lastMove = DateTime.now();
    _poll = Timer.periodic(pollEvery, (timer) async {
      if (busy) return;
      if (!_current(run, client)) {
        timer.cancel();
        return;
      }
      busy = true;
      try {
        final provider = await _provider(client);
        if (!_current(run, client)) return;
        if (provider == null) {
          if (++misses >= 10) {
            timer.cancel();
            _fail(VoiceModelFailure.engine);
          }
          return;
        }
        misses = 0;
        if (provider.usable) {
          timer.cancel();
          await _finish(run, client, assets);
        } else if (provider.phase == 'failed') {
          timer.cancel();
          _fail(_providerFailure(provider.preparation));
        } else if (provider.phase == 'cancelled' || provider.phase == 'unprepared') {
          timer.cancel();
          if (_cancelled || !announce) {
            state = state.copyWith(status: VoiceModelStatus.absent, doneBytes: files.presentBytes(assets));
          } else {
            _fail(VoiceModelFailure.unknown);
          }
        } else {
          final p = provider.preparation;
          final bytes = p.phase == 'downloading' ? (p.completedBytes ?? 0) : -1;
          final now = DateTime.now();
          if (bytes != lastBytes || bytes < 0) {
            lastBytes = bytes;
            lastMove = now;
          } else if (now.difference(lastMove) > stall) {
            timer.cancel();
            try {
              await client.cancelSpeechPreparation(voiceModelProviderId, timeout: const Duration(seconds: 20));
            } catch (_) {}
            if (_current(run, client)) _fail(VoiceModelFailure.timeout);
            return;
          }
          _show(provider, files, assets);
        }
      } catch (_) {
        if (++misses >= 10 && _current(run, client)) {
          timer.cancel();
          _fail(VoiceModelFailure.engine);
        }
      } finally {
        busy = false;
      }
    });
  }

  void _show(SpeechProviderView provider, VoiceModelFiles files, List<VoiceModelAsset> assets) {
    final p = provider.preparation;
    if (p.phase == 'downloading') {
      final done = assets
          .where((a) => a.name != p.resource && files.complete([a]))
          .fold<int>(0, (n, a) => n + a.bytes);
      state = state.copyWith(
        status: VoiceModelStatus.downloading,
        doneBytes: done + (p.completedBytes ?? 0),
        totalBytes: _total(assets),
      );
      _notice(VoiceModelStatus.downloading);
    } else {
      state = state.copyWith(status: VoiceModelStatus.preparing, doneBytes: _total(assets), totalBytes: _total(assets));
      _notice(VoiceModelStatus.preparing);
    }
  }

  Future<void> _finish(int run, DshClient client, List<VoiceModelAsset> assets) async {
    try {
      final catalog = await client.speechCatalog();
      if (!_current(run, client)) return;
      if (catalog != null && catalog.providerId != voiceModelProviderId) {
        await client.configureSpeech(providerId: voiceModelProviderId);
      }
    } catch (_) {
    }
    if (!_current(run, client)) return;
    _settledReady(_total(assets));
    _events.add(const VoiceModelEvent(VoiceModelEventKind.ready));
    final text = noticeText;
    _line(_foreground || text == null ? null : text.ready);
  }

  void _settledReady(int total) {
    _poll?.cancel();
    state = state.copyWith(status: VoiceModelStatus.ready, doneBytes: total, totalBytes: total, clearFailure: true);
    if (state.wanted) unawaited(_setWanted(false));
  }

  void _fail(VoiceModelFailure failure, {int? neededBytes}) {
    _poll?.cancel();
    if (!ref.mounted) return;
    unawaited(_setWanted(false));
    state = state.copyWith(status: VoiceModelStatus.failed, failure: failure, neededBytes: neededBytes);
    _events.add(VoiceModelEvent(VoiceModelEventKind.failed, failure: failure, neededBytes: neededBytes));
    final text = noticeText;
    _line(_foreground || text == null ? null : text.failed);
  }

  void _notice(VoiceModelStatus status) {
    final text = noticeText;
    if (text == null) return;
    final percent = status == VoiceModelStatus.preparing ? -1 : ((state.fraction ?? 0) * 100).floor();
    _line(percent < 0 ? text.preparing : text.downloading(percent), progress: percent);
  }

  void _line(String? text, {int? progress}) => _gate.add(text, text == null ? null : progress);

  bool _alive(int run) => ref.mounted && run == _run;

  bool _current(int run, DshClient client) => _alive(run) && identical(client, _client);

  static bool _preparing(String phase) =>
      const {'downloading', 'checking', 'loading', 'waking', 'cancelling'}.contains(phase);

  static int _total(List<VoiceModelAsset> assets) => assets.fold<int>(0, (n, a) => n + a.bytes);

  static Future<SpeechProviderView?> _provider(DshClient client) async {
    final catalog = await client.speechCatalog().timeout(const Duration(seconds: 6));
    return catalog?.providers.where((p) => p.id == voiceModelProviderId).firstOrNull;
  }

  static VoiceModelFailure _providerFailure(SpeechPreparation p) => switch (p.failure?.reason) {
    'network' || 'dns' => VoiceModelFailure.network,
    'timeout' => VoiceModelFailure.timeout,
    'certificate' => VoiceModelFailure.certificate,
    'http' => VoiceModelFailure.server,
    'integrity' => VoiceModelFailure.integrity,
    'storage' => VoiceModelFailure.storage,
    _ => VoiceModelFailure.unknown,
  };
}

final voiceModelProvider = NotifierProvider<VoiceModelController, VoiceModelState>(VoiceModelController.new);

String voiceModelMegabytes(int bytes) => '${(bytes / 1000000).round()} MB';
