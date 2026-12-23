final class TavernBackupInfo {
  const TavernBackupInfo({
    required this.createdAt,
    required this.sqliteUserVersion,
    required this.fileCount,
    required this.totalBytes,
  });

  final DateTime createdAt;
  final int sqliteUserVersion;
  final int fileCount;

  final int totalBytes;
}
