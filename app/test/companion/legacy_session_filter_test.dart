import 'dart:convert';

import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('old room bindings hide only their own host and session', () async {
    const local = HostRef.local;
    const remote = HostRef.ssh('box');
    final key = '${local.kind.name}:${local.id}';
    SharedPreferences.setMockInitialValues({
      'companion_sessions': jsonEncode({
        key: {'id': 'old'},
        'character:${jsonEncode(key)}:"alternate"': {'id': 'alternate'},
      }),
    });
    final scope = ProviderContainer();
    addTearDown(scope.dispose);
    await scope.read(companionSessionsProvider.future);
    final hidden = scope.read(companionSessionFilterProvider);
    expect(hidden(local, 'old'), isTrue);
    expect(hidden(local, 'alternate'), isTrue);
    expect(hidden(remote, 'old'), isFalse);
    expect(hidden(local, 'work'), isFalse);
  });
}
