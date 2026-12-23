import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

@visibleForTesting
bool? debugDesktop;

const desktopTitleBar = 40.0;

bool get isDesktop => debugDesktop ?? (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
