class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, {this.preRelease = const [], this.build});

  final int major;
  final int minor;
  final int patch;

  final List<String> preRelease;

  final int? build;

  static final _pattern = RegExp(r'^[vV]?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?(?:\+([0-9A-Za-z.-]+))?$');

  static AppVersion? tryParse(String? input) {
    final m = _pattern.firstMatch(input?.trim() ?? '');
    if (m == null) return null;
    final pre = m.group(4);
    if (pre != null && pre.split('.').any((p) => p.isEmpty)) return null;
    return AppVersion(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3) ?? '0'),
      preRelease: pre == null ? const [] : pre.split('.'),
      build: int.tryParse(m.group(5) ?? ''),
    );
  }

  AppVersion withBuild(int? build) => AppVersion(major, minor, patch, preRelease: preRelease, build: build);

  bool get isPreRelease => preRelease.isNotEmpty;

  String get name => '$major.$minor.$patch${isPreRelease ? '-${preRelease.join('.')}' : ''}';

  @override
  int compareTo(AppVersion other) {
    for (final (a, b) in [(major, other.major), (minor, other.minor), (patch, other.patch)]) {
      if (a != b) return a.compareTo(b);
    }
    final pre = _comparePreRelease(preRelease, other.preRelease);
    if (pre != 0) return pre;
    if (build != null && other.build != null) return build!.compareTo(other.build!);
    return 0;
  }

  bool isNewerThan(AppVersion other) => compareTo(other) > 0;

  static int _comparePreRelease(List<String> a, List<String> b) {
    if (a.isEmpty || b.isEmpty) return a.isEmpty == b.isEmpty ? 0 : (a.isEmpty ? 1 : -1);
    for (var i = 0; i < a.length && i < b.length; i++) {
      final x = int.tryParse(a[i]);
      final y = int.tryParse(b[i]);
      final c = switch ((x, y)) {
        (final x?, final y?) => x.compareTo(y),
        (_?, null) => -1,
        (null, _?) => 1,
        (null, null) => a[i].compareTo(b[i]),
      };
      if (c != 0) return c;
    }
    return a.length.compareTo(b.length);
  }

  @override
  bool operator ==(Object other) => other is AppVersion && compareTo(other) == 0 && build == other.build;

  @override
  int get hashCode => Object.hash(name, build);

  @override
  String toString() => build == null ? name : '$name+$build';
}
