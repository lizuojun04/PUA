import 'dart:convert';
import 'dart:typed_data';

final class StChatDocument {
  factory StChatDocument({
    required String fileName,
    required Map<String, Object?> header,
    required List<Map<String, Object?>> messages,
  }) {
    final copiedHeader = _objectSnapshot(header, 'header');
    final copiedMessages = <Map<String, Object?>>[];
    for (var i = 0; i < messages.length; i++) {
      copiedMessages.add(_objectSnapshot(messages[i], 'messages[$i]'));
    }
    return StChatDocument._(
      fileName,
      copiedHeader,
      List<Map<String, Object?>>.unmodifiable(copiedMessages),
      List<int>.unmodifiable(List<int>.generate(messages.length, (index) => index + 2)),
      1,
    );
  }

  const StChatDocument._(this.fileName, this.header, this.messages, this.messageLines, this.headerLineNumber);

  factory StChatDocument.decode(String fileName, Uint8List bytes) {
    Map<String, Object?>? header;
    final messages = <Map<String, Object?>>[];
    final messageLines = <int>[];
    var start = _startsWithBom(bytes) ? 3 : 0;
    var lineNumber = 1;
    var headerLineNumber = 1;

    while (start < bytes.length) {
      var end = start;
      while (end < bytes.length && bytes[end] != 10 && bytes[end] != 13) {
        end++;
      }
      final lineBytes = Uint8List.sublistView(bytes, start, end);
      if (_startsWithBom(lineBytes)) {
        throw StChatFormatException(fileName, lineNumber, 'A BOM is only allowed at the start of the file.');
      }
      final String line;
      try {
        line = utf8.decode(lineBytes, allowMalformed: false);
      } on FormatException {
        throw StChatFormatException(fileName, lineNumber, 'Invalid UTF-8.');
      }

      if (!_blankJsonLine(line)) {
        final Object? decoded;
        try {
          decoded = jsonDecode(line);
        } on FormatException catch (error) {
          throw StChatFormatException(fileName, lineNumber, error.message);
        }
        if (decoded is! Map<String, Object?>) {
          throw StChatFormatException(fileName, lineNumber, 'Expected a JSON object.');
        }
        final Map<String, Object?> object;
        try {
          object = _objectSnapshot(decoded, header == null ? 'header' : 'message');
        } on ArgumentError catch (error) {
          throw StChatFormatException(fileName, lineNumber, '${error.message}');
        }
        if (header == null) {
          header = object;
          headerLineNumber = lineNumber;
        } else {
          messages.add(object);
          messageLines.add(lineNumber);
        }
      }

      start = end;
      if (start < bytes.length) {
        final delimiter = bytes[start++];
        if (delimiter == 13 && start < bytes.length && bytes[start] == 10) {
          start++;
        }
        lineNumber++;
      }
    }

    if (header == null) {
      throw StChatFormatException(fileName, 1, 'The document has no JSON header.');
    }
    return StChatDocument._(
      fileName,
      header,
      List<Map<String, Object?>>.unmodifiable(messages),
      List<int>.unmodifiable(messageLines),
      headerLineNumber,
    );
  }

  final String fileName;
  final Map<String, Object?> header;
  final List<Map<String, Object?>> messages;

  final int headerLineNumber;

  final List<int> messageLines;

  Uint8List encode() {
    final output = BytesBuilder(copy: false);
    final encoder = JsonUtf8Encoder();
    output.add(encoder.convert(header));
    for (final message in messages) {
      output.addByte(10);
      output.add(encoder.convert(message));
    }
    return output.takeBytes();
  }
}

final class StChatFormatException extends FormatException {
  StChatFormatException(this.fileName, this.lineNumber, String detail) : super('$fileName:$lineNumber: $detail');

  final String fileName;
  final int lineNumber;
}

bool _startsWithBom(Uint8List bytes) => bytes.length >= 3 && bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf;

bool _blankJsonLine(String line) {
  for (final codeUnit in line.codeUnits) {
    if (codeUnit != 32 && codeUnit != 9) {
      return false;
    }
  }
  return true;
}

Map<String, Object?> _objectSnapshot(Map<String, Object?> source, String path) =>
    _jsonSnapshot(source, Set<Object>.identity(), path) as Map<String, Object?>;

Object? _jsonSnapshot(Object? value, Set<Object> ancestors, String path) {
  if (value == null || value is String || value is bool) {
    return value;
  }
  if (value is num) {
    if (!value.isFinite) {
      throw ArgumentError('Non-finite JSON number at $path.');
    }
    return value;
  }
  if (value is List<Object?>) {
    if (!ancestors.add(value)) {
      throw ArgumentError('Cyclic JSON container at $path.');
    }
    try {
      return List<Object?>.unmodifiable([
        for (var i = 0; i < value.length; i++) _jsonSnapshot(value[i], ancestors, '$path[$i]'),
      ]);
    } finally {
      ancestors.remove(value);
    }
  }
  if (value is Map<Object?, Object?>) {
    if (!ancestors.add(value)) {
      throw ArgumentError('Cyclic JSON container at $path.');
    }
    try {
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is! String) {
          throw ArgumentError('Non-string JSON object key at $path.');
        }
        result[key] = _jsonSnapshot(entry.value, ancestors, '$path.$key');
      }
      return Map<String, Object?>.unmodifiable(result);
    } finally {
      ancestors.remove(value);
    }
  }
  throw ArgumentError('Non-JSON value at $path (${value.runtimeType}).');
}
