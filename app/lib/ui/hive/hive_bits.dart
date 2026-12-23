import '../../l10n/l10n.dart';

String hiveAgo(L10n l10n, int time, int now) {
  final seconds = (now - time) ~/ 1000;
  return switch (seconds) {
    < 8 => l10n.hiveJustNow,
    < 60 => l10n.hiveSecondsAgo(seconds),
    < 3600 => l10n.hiveMinutesAgo(seconds ~/ 60),
    < 86400 => l10n.hiveHoursAgo(seconds ~/ 3600),
    _ => l10n.hiveDaysAgo(seconds ~/ 86400),
  };
}
