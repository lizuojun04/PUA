import 'dart:io';

abstract final class LinuxProcess {
  static final run = _linuxOnly(Process.run);
  static final start = _linuxOnly(Process.start);

  static T _linuxOnly<T extends Function>(T launch) {
    if (!Platform.isLinux) throw UnsupportedError('Linux desktop subprocess');
    return launch;
  }
}
