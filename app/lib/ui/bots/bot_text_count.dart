import 'package:intl/intl.dart';

String formatBotTextCount(int count, String locale) => NumberFormat.decimalPattern(locale).format(count);
