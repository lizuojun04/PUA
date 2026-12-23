import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../update/update_config.dart' show updateRepo;

final githubStarsProvider = NotifierProvider<GithubStars, int?>(GithubStars.new);

class GithubStars extends Notifier<int?> {
  DateTime? _asked;

  @override
  int? build() => null;

  Future<void> refresh() async {
    final now = DateTime.now();
    final asked = _asked;
    if (asked != null && now.difference(asked) < const Duration(minutes: 10)) return;
    _asked = now;
    final stars =
        await _count(Uri.https('go.chimneys.ai', '/api/github/stars'), 'stars') ??
        await _count(Uri.https('api.github.com', '/repos/$updateRepo'), 'stargazers_count');
    if (stars != null && ref.mounted) state = stars;
  }

  static Future<int?> _count(Uri url, String field) async {
    try {
      final response = await http.get(url).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final stars = (jsonDecode(response.body) as Map<String, Object?>)[field];
      return stars is int && stars >= 0 ? stars : null;
    } on Object {
      return null;
    }
  }
}
