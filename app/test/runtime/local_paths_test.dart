import 'package:dsh_app/runtime/local_paths.dart';
import 'package:dsh_app/state/sessions_state.dart' show localWorkspaceDir;
import 'package:dsh_app/ui/workspace/workspace_format.dart' show localHome;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android workspace uses the local guest home', () {
    expect(LocalPaths.home, '/root');
    expect(localHome, '/root');
    expect(localWorkspaceDir, '/root/workspace');
  });
}
