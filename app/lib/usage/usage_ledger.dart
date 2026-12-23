import 'dart:convert';
import 'dart:math';

enum UsageCount {
  turns,

  voice,

  phone,

  share,

  gen,

  tavern,

  room,

  call,
}

const usageCountsV3 = {UsageCount.tavern, UsageCount.room, UsageCount.call};

const usageContract = 3;

const usagePayloadKeys = {'v', 'iid', 'day', 'app', 'build', 'sdk', 'abi', 'maker', 'lang', 'engine', 'counts'};

const usagePayloadKeysV2 = {...usagePayloadKeys, 'model', 'rom'};

final usageCountKeys = {
  for (final c in UsageCount.values)
    if (!usageCountsV3.contains(c)) c.name,
  'plugins',
};

final usageCountKeysV3 = {...usageCountKeys, for (final c in usageCountsV3) c.name, 'tok_in', 'tok_out'};

const usageCountLimits = {'turns': 5000, 'voice': 2000, 'phone': 2000, 'share': 1000, 'gen': 1000, 'plugins': 500};

const usageCountLimitsV3 = {'tavern': 5000, 'room': 1000, 'call': 500, 'tok_in': 2000000000, 'tok_out': 200000000};

const usageAbis = {'arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'};

const usageEngineModes = {'direct', 'proot'};

const usageBackfillDays = 7;

const usageMaxTries = 3;

const usageIidLifetime = Duration(days: 90);

String usageDay(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

DateTime? _parseDay(String day) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(day);
  if (m == null) return null;
  final date = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  return usageDay(date) == day ? date : null;
}

DateTime _hostToday(DateTime now) {
  final t = now.toUtc().add(const Duration(hours: 8));
  return DateTime(t.year, t.month, t.day);
}

String newUsageIid([Random? random]) {
  final r = random ?? Random.secure();
  return base64Url.encode([for (var i = 0; i < 16; i++) r.nextInt(256)]).replaceAll('=', '');
}

class UsageDayRecord {
  UsageDayRecord({
    Map<UsageCount, int>? counts,
    this.plugins = 0,
    this.engine,
    this.tries = 0,
    this.tokensIn = 0,
    this.tokensOut = 0,
  }) : counts = counts ?? {};

  factory UsageDayRecord.fromJson(Map<String, Object?> json) {
    int n(Object? v) => v is int && v >= 0 ? v : 0;
    final engine = json['engine'];
    return UsageDayRecord(
      counts: {for (final c in UsageCount.values) c: n(json[c.name])},
      plugins: n(json['plugins']),
      engine: engine is String && usageEngineModes.contains(engine) ? engine : null,
      tries: n(json['tries']),
      tokensIn: n(json['tok_in']),
      tokensOut: n(json['tok_out']),
    );
  }

  final Map<UsageCount, int> counts;

  int tokensIn;

  int tokensOut;

  int plugins;

  String? engine;

  int tries;

  int operator [](UsageCount c) => counts[c] ?? 0;

  Map<String, Object?> toJson() => {
    for (final c in UsageCount.values) c.name: this[c],
    'plugins': plugins,
    'tok_in': tokensIn,
    'tok_out': tokensOut,
    'engine': ?engine,
    'tries': tries,
  };
}

class UsageLedger {
  UsageLedger({Map<String, UsageDayRecord>? days, this.lastPlugins = 0}) : days = days ?? {};

  factory UsageLedger.decode(String? text) {
    if (text == null || text.isEmpty) return UsageLedger();
    try {
      final json = jsonDecode(text);
      if (json is! Map<String, Object?>) return UsageLedger();
      final days = json['days'];
      final plugins = json['lastPlugins'];
      return UsageLedger(
        days: {
          if (days is Map<String, Object?>)
            for (final MapEntry(:key, :value) in days.entries)
              if (_parseDay(key) != null && value is Map<String, Object?>) key: UsageDayRecord.fromJson(value),
        },
        lastPlugins: plugins is int && plugins >= 0 ? plugins : 0,
      );
    } on FormatException {
      return UsageLedger();
    }
  }

  final Map<String, UsageDayRecord> days;

  int lastPlugins;

  String encode() => jsonEncode({
    'days': {for (final MapEntry(:key, :value) in days.entries) key: value.toJson()},
    'lastPlugins': lastPlugins,
  });

  UsageDayRecord _today(DateTime now) => days.putIfAbsent(usageDay(now), () => UsageDayRecord(plugins: lastPlugins));

  void touch(DateTime now) => _today(now);

  void tokens(int input, int output, DateTime now) {
    if (input <= 0 && output <= 0) return;
    final day = _today(now);
    const cap = 1 << 50;
    day.tokensIn = min(cap, day.tokensIn + max(0, input));
    day.tokensOut = min(cap, day.tokensOut + max(0, output));
  }

  void count(UsageCount c, DateTime now) {
    final day = _today(now);
    day.counts[c] = day[c] + 1;
  }

  void plugins(int installed, DateTime now) {
    lastPlugins = max(0, installed);
    _today(now).plugins = lastPlugins;
  }

  void engine(String mode, DateTime now) {
    if (usageEngineModes.contains(mode)) _today(now).engine = mode;
  }

  List<String> due(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final local = DateTime(now.year, now.month, now.day - usageBackfillDays);
    final host = _hostToday(now);
    final hostOldest = DateTime(host.year, host.month, host.day - usageBackfillDays);
    final oldest = hostOldest.isAfter(local) ? hostOldest : local;
    days.removeWhere((key, record) {
      final day = _parseDay(key);
      return day == null || day.isBefore(oldest) || record.tries >= usageMaxTries;
    });
    return [
      for (final key in days.keys)
        if (_parseDay(key)!.isBefore(today)) key,
    ]..sort();
  }

  void sent(String day) => days.remove(day);

  void drop(String day) => days.remove(day);

  void failed(String day) {
    final record = days[day];
    if (record == null) return;
    record.tries++;
    if (record.tries >= usageMaxTries) days.remove(day);
  }
}

class UsageDevice {
  const UsageDevice({
    this.app = '',
    this.build = 0,
    this.sdk = 0,
    this.abi = '',
    this.maker = '',
    this.model = '',
    this.rom = '',
  });

  final String app;

  final int build;
  final int sdk;

  final String abi;

  final String maker;

  final String model;

  final String rom;
}

String usageMaker(String raw) {
  final kept = raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ._-]'), '').replaceFirst(RegExp(r'^[^a-z0-9]+'), '');
  final cut = (kept.length > 32 ? kept.substring(0, 32) : kept).trim();
  return cut.isEmpty ? 'unknown' : cut;
}

Map<String, Object> usagePayload({
  required String iid,
  required String day,
  required UsageDayRecord record,
  required UsageDevice device,
  required String lang,
  int version = usageContract,
}) {
  final v = device.model.isNotEmpty && device.rom.isNotEmpty ? version.clamp(1, usageContract) : 1;
  int capped(String key, int n) => min(n, usageCountLimits[key] ?? usageCountLimitsV3[key]!);
  return {
    'v': v,
    'iid': iid,
    'day': day,
    'app': device.app,
    'build': device.build,
    'sdk': device.sdk,
    'abi': device.abi,
    'maker': device.maker,
    if (v >= 2) ...{'model': device.model, 'rom': device.rom},
    'lang': lang,
    'engine': record.engine ?? 'none',
    'counts': {
      for (final c in UsageCount.values)
        if (v >= 3 || !usageCountsV3.contains(c)) c.name: capped(c.name, record[c]),
      'plugins': capped('plugins', record.plugins),
      if (v >= 3) ...{'tok_in': capped('tok_in', record.tokensIn), 'tok_out': capped('tok_out', record.tokensOut)},
    },
  };
}

String? usageProblem(Map<String, Object?> body, DateTime now) {
  bool matches(Object? v, String pattern) => v is String && RegExp(pattern).hasMatch(v);
  bool within(Object? v, int low, int high) => v is int && v >= low && v <= high;
  final v = body['v'];
  if (v != 1 && v != 2 && v != 3) return 'v';
  final keys = v == 1 ? usagePayloadKeys : usagePayloadKeysV2;
  for (final key in body.keys) {
    if (!keys.contains(key)) return key;
  }
  for (final key in keys) {
    if (!body.containsKey(key)) return key;
  }
  if (!matches(body['iid'], r'^[A-Za-z0-9_-]{21}[AQgw]$')) return 'iid';
  final day = body['day'];
  final date = day is String ? _parseDay(day) : null;
  final host = _hostToday(now);
  if (date == null ||
      date.isBefore(DateTime(host.year, host.month, host.day - usageBackfillDays)) ||
      date.isAfter(DateTime(host.year, host.month, host.day + 1))) {
    return 'day';
  }
  if (!matches(body['app'], r'^\d{1,3}\.\d{1,3}\.\d{1,3}(?:-[0-9A-Za-z.]{1,20})?$')) return 'app';
  if (!within(body['build'], 1, 2100000000)) return 'build';
  if (!within(body['sdk'], 26, 60)) return 'sdk';
  if (!usageAbis.contains(body['abi'])) return 'abi';
  if (!matches(body['maker'], r'^[A-Za-z0-9][A-Za-z0-9 ._-]{0,31}$')) return 'maker';
  if (v != 1 && !matches(body['model'], r'^[A-Za-z0-9][A-Za-z0-9 ._-]{0,31}$')) return 'model';
  if (v != 1 && !matches(body['rom'], r'^[A-Za-z0-9][A-Za-z0-9 ._-]{0,31}$')) return 'rom';
  if (!matches(body['lang'], r'^[a-z]{2,3}(?:-[A-Za-z0-9]{2,8})?$')) return 'lang';
  if (!{...usageEngineModes, 'none'}.contains(body['engine'])) return 'engine';
  final counts = body['counts'];
  if (counts is! Map<String, Object?>) return 'counts';
  final countKeys = v == 3 ? usageCountKeysV3 : usageCountKeys;
  for (final key in counts.keys) {
    if (!countKeys.contains(key)) return 'counts.$key';
  }
  final limits = {...usageCountLimits, if (v == 3) ...usageCountLimitsV3};
  for (final MapEntry(:key, value: limit) in limits.entries) {
    if (!within(counts[key], 0, limit)) return 'counts.$key';
  }
  return null;
}

enum UsageReply {
  sent,

  refused,

  closed,

  later;

  static UsageReply of(int? status) => switch (status) {
    final int s when s >= 200 && s < 300 => sent,
    400 || 413 || 415 => refused,
    404 => closed,
    _ => later,
  };
}
