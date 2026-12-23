import 'package:flutter/widgets.dart';

import '../../theme/theme.dart';

Color? nativeToneColor(DshColors dsh, String? tone) => switch (tone) {
  'good' => dsh.success,
  'warn' => dsh.warning,
  'bad' => dsh.danger,
  'info' => dsh.info,
  _ => null,
};
