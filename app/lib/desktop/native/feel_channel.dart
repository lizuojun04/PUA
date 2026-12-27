import '../channels.dart';

Future<Object?> handleFeelChannel(String method, Object? arguments) async => switch (method) {
  'probe' => const {'haptics': false, 'sounds': false},
  'load' || 'play' || 'stop' || 'release' => null,
  _ => DesktopChannels.notAvailable,
};
