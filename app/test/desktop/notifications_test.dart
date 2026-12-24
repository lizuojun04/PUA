import 'package:dsh_app/desktop/notifications.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const hosts = HostsState(
    ssh: [
      SshHostConfig(id: 'private', name: 'Private', host: 'qh01', user: ''),
      SshHostConfig(id: 'saved', name: 'Lab', host: 'qh01', user: '', auth: SshAuthMethod.openSsh),
    ],
  );

  test('notification activation selects the owner SSH alias, local computer or paired computer', () {
    for (final host in [HostRef.thisComputer, const HostRef.ssh('saved'), const HostRef.computer('paired')]) {
      expect(notificationHost(notificationAlias(host, hosts)!, hosts), host);
    }
    expect(notificationHost('missing', hosts), isNull);
    expect(notificationHost('qh01', hosts), const HostRef.ssh('saved'));
    expect(notificationAlias(const HostRef.ssh('private'), hosts), isNull);
  });
}
