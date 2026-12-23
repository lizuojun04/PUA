import '../channels.dart';
import '../window.dart';

Future<Object?> handleAppChannel(String method, Object? arguments) async {
  switch (method) {
    case 'bringToFront':
      await DesktopWindow.instance.bringForward();
      return null;
    case 'setRefreshRateMode' || 'setFrameActive':
      return null;
  }
  return DesktopChannels.notAvailable;
}
