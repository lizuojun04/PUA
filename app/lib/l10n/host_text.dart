String? localizedHostText(Map<String, String?> text, {required String locale, String? fallback}) {
  final tag = locale.replaceAll('_', '-');
  final language = tag.split('-').first.toLowerCase();
  final keys = <String>{
    if (tag != 'zh') tag,
    if (language == 'zh') ...['zh-CN', 'zh-Hans', 'zh', 'en'] else ...[language, 'en', 'zh-CN', 'zh-Hans', 'zh'],
  };
  for (final key in keys) {
    final value = text[key]?.trim();
    if (value != null && value.isNotEmpty) return value;
  }
  final value = fallback?.trim();
  return value == null || value.isEmpty ? null : value;
}
