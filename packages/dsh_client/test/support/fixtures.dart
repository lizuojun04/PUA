import 'dart:convert';
import 'dart:io';

List<Object?> loadJsonl(String name) =>
    File('test/fixtures/$name').readAsLinesSync().where((line) => line.trim().isNotEmpty).map(jsonDecode).toList();

Object? loadJson(String name) => jsonDecode(File('test/fixtures/$name').readAsStringSync());
