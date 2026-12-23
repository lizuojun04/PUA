import 'dart:convert';
import 'dart:io';

({String text, String rawText}) decodeAuthoringText(List<int> bytes) {
  final text = utf8.decode(bytes);
  final hasBom = bytes.length >= 3 && bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf;
  return (text: text, rawText: hasBom ? '\uFEFF$text' : text);
}

Future<({String text, String rawText})> readAuthoringText(File file) async {
  final bytes = await file.readAsBytes();
  try {
    return decodeAuthoringText(bytes);
  } on FormatException {
    throw FileSystemException("Failed to decode data using encoding 'utf-8'", file.path);
  }
}
