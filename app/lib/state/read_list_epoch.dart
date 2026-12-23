import 'package:flutter_riverpod/flutter_riverpod.dart';

class ReadListCredentialEpoch extends Notifier<int> {
  @override
  int build() => 0;

  void advance() => state++;
}

final readListCredentialEpochProvider = NotifierProvider<ReadListCredentialEpoch, int>(ReadListCredentialEpoch.new);
