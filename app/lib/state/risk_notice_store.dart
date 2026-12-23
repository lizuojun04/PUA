import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class RiskNoticeStore {
  Future<bool> silenced(String id);

  Future<void> silence(String id);
}

class PrefsRiskNoticeStore implements RiskNoticeStore {
  const PrefsRiskNoticeStore();

  static const key = 'risk_notice.silenced';

  @override
  Future<bool> silenced(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(key)?.contains(id) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> silence(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = {...?prefs.getStringList(key), id}.toList()..sort();
      await prefs.setStringList(key, ids);
    } catch (_) {
    }
  }
}

final riskNoticeStoreProvider = Provider<RiskNoticeStore>((ref) => const PrefsRiskNoticeStore());
