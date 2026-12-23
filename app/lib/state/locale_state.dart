import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import 'notify_state.dart';

enum AppLanguage {
  system,
  zh,
  en;

  Locale? get locale => switch (this) {
    AppLanguage.system => null,
    AppLanguage.zh => AppLocale.zhCN,
    AppLanguage.en => AppLocale.en,
  };

  static AppLanguage parse(String? v) =>
      AppLanguage.values.firstWhere((l) => l.name == v, orElse: () => AppLanguage.system);
}

class AppLanguageController extends Notifier<AppLanguage> {
  static const prefsKey = 'app_language';

  static AppLanguage initial = AppLanguage.system;

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      initial = AppLanguage.parse(prefs.getString(prefsKey));
    } catch (_) {
    }
  }

  @override
  AppLanguage build() => initial;

  Future<void> set(AppLanguage language) async {
    if (language == state) return;
    state = language;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, language.name);
    final channel = ref.read(notifyChannelProvider);
    unawaited(channel.status());
    unawaited(channel.refreshChannels(locale: language.locale?.languageCode));
  }
}

final appLanguageProvider = NotifierProvider<AppLanguageController, AppLanguage>(AppLanguageController.new);
