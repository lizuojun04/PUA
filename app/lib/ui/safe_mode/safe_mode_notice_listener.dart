import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../runtime/runtime_state.dart';

class SafeModeNoticeListener extends ConsumerWidget {
  const SafeModeNoticeListener({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<RuntimeNotice?>(localRuntimeProvider.select((s) => s.notice), (previous, next) {
      if (next == null || next.seq == previous?.seq) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(next.text), duration: const Duration(seconds: 6)));
    });
    return child;
  }
}
