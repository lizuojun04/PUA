import 'dart:convert';
import 'dart:io';

const voiceModelProviderId = 'sensevoice-local';

const voiceInputBundle = '@deepseek-ai/dsh-experimental-voice-input-bundle';

abstract final class VoiceModelPaths {
  static const dataRoot = '/root/.dsh/speech-to-text/sensevoice';
  static const models = '$dataRoot/models';
  static const recognizerDir = '$models/sensevoice-onnx';
  static const vadDir = '$models/silero';
  static const lock =
      '/opt/dsh/node_modules/@deepseek-ai/dsh-experimental-speech-to-text-sensevoice/runtime/assets.json';

  static const partSuffix = '.pua.part';

  static const staging = '$dataRoot/pua-staging';
}

const voiceModelMirrors = <String, List<String>>{
  'c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51': [
    'https://www.modelscope.cn/models/pengzhendong/sherpa-onnx-sense-voice-zh-en-ja-ko-yue/resolve/73eca47697f980daa3d16112404174b6b950b514/model.int8.onnx',
  ],
  'f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc': [
    'https://www.modelscope.cn/models/pengzhendong/sherpa-onnx-sense-voice-zh-en-ja-ko-yue/resolve/73eca47697f980daa3d16112404174b6b950b514/tokens.txt',
  ],
  'a35ebf52fd3ce5f1469b2a36158dba761bc47b973ea3382b3186ca15b1f5af28': [
    'https://www.modelscope.cn/models/pengzhendong/silero-vad/resolve/370539c71ec0ac703627938064cf31c1852186d7/v4/silero_vad.onnx',
  ],
};

class VoiceModelAsset {
  const VoiceModelAsset({required this.name, required this.bytes, required this.sha256, required this.guestDir});

  final String name;
  final int bytes;
  final String sha256;

  final String guestDir;

  String get guestPath => '$guestDir/$name';

  List<Uri> get mirrors => [for (final url in voiceModelMirrors[sha256] ?? const <String>[]) Uri.parse(url)];
}

List<VoiceModelAsset>? parseVoiceModelLock(String json) {
  try {
    final lock = jsonDecode(json);
    if (lock is! Map) return null;
    VoiceModelAsset? asset(Object? raw, String dir) {
      if (raw is! Map) return null;
      final name = raw['name'];
      final bytes = raw['bytes'];
      final sha = raw['sha256'];
      if (name is! String || bytes is! int || sha is! String) return null;
      if (name.isEmpty || name.contains('/') || name.startsWith('.') || bytes <= 0) return null;
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) return null;
      return VoiceModelAsset(name: name, bytes: bytes, sha256: sha, guestDir: dir);
    }

    final models = lock['models'];
    final assets = [
      asset(models is Map ? models['int8'] : null, VoiceModelPaths.recognizerDir),
      asset(lock['tokens'], VoiceModelPaths.recognizerDir),
      asset(lock['vad'], VoiceModelPaths.vadDir),
    ];
    if (assets.any((a) => a == null)) return null;
    return assets.cast<VoiceModelAsset>();
  } catch (_) {
    return null;
  }
}

class VoiceModelFiles {
  VoiceModelFiles(this.rootfs);

  final Directory rootfs;

  File host(String guestPath) => File('${rootfs.path}/${guestPath.replaceFirst(RegExp(r'^/+'), '')}');

  List<VoiceModelAsset>? assets() {
    try {
      final lock = host(VoiceModelPaths.lock);
      if (!lock.existsSync()) return null;
      return parseVoiceModelLock(lock.readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  int presentBytes(List<VoiceModelAsset> assets) {
    var total = 0;
    for (final a in assets) {
      final file = host(a.guestPath);
      final part = File('${file.path}${VoiceModelPaths.partSuffix}');
      try {
        if (file.existsSync() && file.lengthSync() == a.bytes) {
          total += a.bytes;
        } else if (part.existsSync()) {
          total += part.lengthSync().clamp(0, a.bytes);
        }
      } catch (_) {}
    }
    return total;
  }

  bool complete(List<VoiceModelAsset> assets) => assets.every((a) {
    try {
      final file = host(a.guestPath);
      return file.existsSync() && file.lengthSync() == a.bytes;
    } catch (_) {
      return false;
    }
  });

  Future<void> delete() async {
    await clearStaging();
    final dir = Directory(host(VoiceModelPaths.models).path);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  File staged(VoiceModelAsset asset) {
    final under = asset.guestPath.startsWith('${VoiceModelPaths.models}/')
        ? asset.guestPath.substring(VoiceModelPaths.models.length)
        : '/${asset.name}';
    return host('${VoiceModelPaths.staging}$under');
  }

  Future<void> clearStaging() async {
    final dir = Directory(host(VoiceModelPaths.staging).path);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> promoteStaged(List<VoiceModelAsset> assets) async {
    for (final a in assets) {
      final target = host(a.guestPath);
      await target.parent.create(recursive: true);
      await staged(a).rename(target.path);
    }
    await clearStaging();
  }
}
