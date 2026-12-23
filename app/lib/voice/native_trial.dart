import 'dart:io';

class NativeTrial {
  NativeTrial(this.directory, this.key);

  final Directory directory;

  final String key;

  File _mark(String kind) => File('${directory.path}/.trial-$key.$kind');

  bool blocked() {
    if (_mark('bad').existsSync()) return true;
    final trying = _mark('trying');
    if (!trying.existsSync()) return false;
    _mark('bad').writeAsStringSync('', flush: true);
    trying.deleteSync();
    return true;
  }

  bool get failed => _mark('bad').existsSync() || _mark('trying').existsSync();

  bool get proven => _mark('ok').existsSync();

  void begin() {
    directory.createSync(recursive: true);
    _mark('trying').writeAsStringSync('', flush: true);
  }

  void passed() {
    _mark('ok').writeAsStringSync('', flush: true);
    dropped();
  }

  void dropped() {
    final trying = _mark('trying');
    if (trying.existsSync()) trying.deleteSync();
  }
}

class LiveWordsBlocked implements Exception {
  const LiveWordsBlocked();
}
