enum IslandNavigation {
  stay,

  external,

  block,
}

IslandNavigation islandNavigation(Uri base, String url, {bool isMainFrame = true}) {
  if (!isMainFrame) return IslandNavigation.stay;
  final target = Uri.tryParse(url);
  if (target == null) return IslandNavigation.block;
  final web = target.scheme == 'http' || target.scheme == 'https';
  if (!web || target.host.isEmpty) return IslandNavigation.block;
  if (target.scheme == base.scheme && target.host == base.host && target.port == base.port) {
    return IslandNavigation.stay;
  }
  return target.scheme == 'https' && target.userInfo.isEmpty ? IslandNavigation.external : IslandNavigation.block;
}
