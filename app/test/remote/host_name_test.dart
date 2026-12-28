import 'package:dsh_app/state/host_names.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('routes to a Host share the last observed name even after restarting offline', () async {
    SharedPreferences.setMockInitialValues({});
    const ssh = HostRef.ssh('work');
    const paired = HostRef.computer('work');
    const another = HostRef.relay('work');
    final first = ProviderContainer();
    final names = first.read(observedHostNamesProvider.notifier);
    await names.remember(ssh, 'a', 'Old');
    await names.remember(paired, 'a', 'New');
    await names.remember(another, 'b', 'New');
    await names.remember(ssh, 'a', 'Office');
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    await second.read(observedHostNamesProvider.notifier).ready;
    final saved = second.read(observedHostNamesProvider);
    expect(saved[ObservedHostNames.route(paired)], 'Office');
    expect(saved[ObservedHostNames.route(ssh)], 'Office');
    expect(saved[ObservedHostNames.route(another)], 'New');
  });
}
