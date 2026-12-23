import 'dart:convert';

import 'phone_operator_plan.dart';

Stream<PhoneOperatorCommand> parsePhoneOperatorStream(
  Stream<String> chunks, {
  bool? background,
  void Function(List<String>)? onWarnings,
}) async* {
  final reader = PhoneOperatorPlanReader(background: background);
  PhoneOperatorCommand? terminal;
  var receivedStep = false;
  await for (final line in _bounded(chunks).transform(const LineSplitter())) {
    if (line.isEmpty || !line.contains(RegExp(r'[^ \t]'))) continue;
    if (terminal != null) throw const FormatException('data after terminal phone command');
    final command = reader.read(_decode(line));
    if (command.warnings.isNotEmpty) onWarnings?.call(command.warnings);
    if (command is PhoneOperatorStep) {
      receivedStep = true;
      yield command;
    } else {
      terminal = command;
    }
  }
  if (terminal != null) {
    yield terminal;
  } else if (!receivedStep) {
    throw const FormatException('empty phone plan');
  }
}

Stream<String> _bounded(Stream<String> chunks) async* {
  var remaining = PhoneOperatorPlanReader.maxTextChars * 6;
  await for (final chunk in chunks) {
    if (chunk.length > remaining) {
      if (remaining > 0) yield chunk.substring(0, remaining);
      throw const FormatException('phone plan JSON too large');
    }
    remaining -= chunk.length;
    yield chunk;
  }
}

Object? _decode(String line) {
  final scopes = <Set<String>?>[];
  for (var i = 0; i < line.length; i++) {
    final char = line.codeUnitAt(i);
    if (scopes.length + 2 > 32 && char != 0x7d && char != 0x5d && char != 0x20 && char != 0x09) {
      throw const FormatException('phone JSON nested too deeply');
    }
    if (char == 0x7b || char == 0x5b) {
      scopes.add(char == 0x7b ? <String>{} : null);
    } else if (char == 0x7d || char == 0x5d) {
      if (scopes.isEmpty) throw const FormatException('unexpected closing delimiter');
      scopes.removeLast();
    } else if (char == 0x22) {
      final start = i;
      var escaped = false;
      for (i++; i < line.length; i++) {
        final c = line.codeUnitAt(i);
        if (c == 0x22) break;
        if (c == 0x5c) {
          escaped = true;
          i++;
        }
      }
      if (i >= line.length) throw const FormatException('unterminated JSON string');
      var next = i + 1;
      while (next < line.length && (line.codeUnitAt(next) == 0x20 || line.codeUnitAt(next) == 0x09)) {
        next++;
      }
      if (next < line.length && line.codeUnitAt(next) == 0x3a) {
        final key = escaped ? jsonDecode(line.substring(start, i + 1)) as String : line.substring(start + 1, i);
        if (scopes.isEmpty || scopes.last?.add(key) != true) {
          throw const FormatException('invalid or duplicate JSON key');
        }
      }
    }
  }
  return jsonDecode(line);
}
