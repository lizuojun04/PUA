class WorkspaceUploadedFile {
  const WorkspaceUploadedFile({required this.name, required this.path, required this.bytes});

  final String name;
  final String path;
  final int bytes;
}

abstract interface class InlineFileUploadCarrier {
  bool canSendInlineFile(Map<String, Object?> args, int encodedDataBytes);
}

abstract interface class WorkspaceUploadCarrier {
  bool get supportsWorkspaceUpload;

  int get maxWorkspaceUploadBytes;

  Future<WorkspaceUploadedFile> uploadWorkspaceFile(String sessionId, List<int> bytes, {required String name});
}
