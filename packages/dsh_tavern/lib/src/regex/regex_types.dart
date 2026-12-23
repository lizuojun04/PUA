final class RegexLimits {
  const RegexLimits({
    this.maxRules = 200,
    this.maxInputBytes = 512 * 1024,
    this.maxOutputBytes = 2 * 1024 * 1024,
    this.maxReplacements = 20000,
    this.timeout = const Duration(milliseconds: 1500),
    this.maxCaptureBytes = 2 * 1024 * 1024,
    this.maxPending = 64,
  });

  final int maxRules;
  final int maxInputBytes;
  final int maxOutputBytes;
  final int maxReplacements;
  final Duration timeout;
  final int maxCaptureBytes;
  final int maxPending;
}

enum RegexDialect { script, nativeKeyword, v3Keyword }

enum RegexCompileStatus { compatible, literalFallback, incompatible, skipped }

final class RegexCompileResult {
  const RegexCompileResult({required this.status, this.code, this.message});

  final RegexCompileStatus status;
  final String? code;
  final String? message;
}

enum RegexMatchStatus { matched, notMatched, skipped }

final class RegexMatchResult {
  const RegexMatchResult({required this.status, required this.compilation, this.code, this.message});

  final RegexMatchStatus status;
  final RegexCompileResult compilation;
  final String? code;
  final String? message;
}

abstract interface class RegexExecutor {
  RegexLimits get limits;

  Future<RegexCompileResult> compile(
    String pattern, {
    RegexDialect dialect = RegexDialect.script,
    bool caseSensitive = true,
  });

  Future<RegexMatchResult> hasMatch(
    String pattern,
    String text, {
    RegexDialect dialect = RegexDialect.script,
    bool caseSensitive = true,
  });
}

final class RegexDisplayWarning {
  const RegexDisplayWarning({
    required this.ruleId,
    required this.ruleName,
    required this.ruleIndex,
    required this.reason,
    required this.message,
  });

  final String ruleId;
  final String ruleName;
  final int ruleIndex;
  final String reason;
  final String message;

  Map<String, Object?> toJson() => {
    'ruleId': ruleId,
    'ruleName': ruleName,
    'ruleIndex': ruleIndex,
    'reason': reason,
    'message': message,
  };
}

typedef RegexDepthLimit = ({num? min, num? max});

extension RegexDepthLimitMatch on RegexDepthLimit {
  bool allows(num? depth) => depth == null || ((min == null || depth >= min!) && (max == null || depth <= max!));
}

final class RegexDisplayResult {
  RegexDisplayResult({
    required this.text,
    Iterable<RegexDisplayWarning> warnings = const [],
    this.replacements = 0,
    this.cancelled = false,
    this.depthLimits = const [],
  }) : warnings = List.unmodifiable(warnings);

  final String text;
  final List<RegexDisplayWarning> warnings;
  final int replacements;
  final bool cancelled;
  final List<RegexDepthLimit> depthLimits;
}

bool regexExceedsUtf8Limit(String text, int limit) {
  if (text.length > limit) return true;
  if (text.length <= limit ~/ 3) return false;
  return regexUtf8Length(text, stopAfter: limit) > limit;
}

int regexUtf8Length(String text, {int? stopAfter}) {
  var bytes = 0;
  for (var index = 0; index < text.length; index++) {
    final unit = text.codeUnitAt(index);
    if (unit <= 0x7f) {
      bytes++;
    } else if (unit <= 0x7ff) {
      bytes += 2;
    } else if (unit >= 0xd800 &&
        unit <= 0xdbff &&
        index + 1 < text.length &&
        text.codeUnitAt(index + 1) >= 0xdc00 &&
        text.codeUnitAt(index + 1) <= 0xdfff) {
      bytes += 4;
      index++;
    } else {
      bytes += 3;
    }
    if (stopAfter != null && bytes > stopAfter) {
      return bytes;
    }
  }
  return bytes;
}
