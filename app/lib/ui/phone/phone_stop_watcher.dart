import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/phone_state.dart';
import '../../state/phone_thought.dart';
import '../../state/phone_turn_end.dart';

class PhoneStopWatcher extends ConsumerWidget {
  const PhoneStopWatcher({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(phoneStopWatcherProvider);
    ref.watch(phoneTurnEndProvider);
    ref.watch(phoneConfirmPendingProvider);
    ref.watch(phoneThoughtsProvider);
    return child;
  }
}
