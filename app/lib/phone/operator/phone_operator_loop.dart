import 'dart:async';
import 'dart:convert';

import 'phone_operator_context.dart';
import 'phone_operator_plan.dart';
import 'phone_operator_stream.dart';
import 'phone_operator_prelaunch.dart';

class PhoneOperatorCancellation {
  PhoneOperatorCancellation() : _deadlineReached = null;
  PhoneOperatorCancellation._round(this._deadlineReached);

  final bool Function()? _deadlineReached;
  final _listeners = <void Function()>{};
  bool _cancelled = false;

  bool get isCancelled {
    if (!_cancelled && (_deadlineReached?.call() ?? false)) cancel();
    return _cancelled;
  }

  void Function() onCancel(void Function() listener) {
    if (isCancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
    return () => _listeners.remove(listener);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = _listeners.toList();
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }
}

enum PhoneOperatorOutcome {
  done,
  skipped,
  expectFailed,
  notFound,
  ambiguous,
  sensitive,
  denied,
  stopped,
  timeout,
  unknown,
}

class PhoneOperatorStepResult {
  const PhoneOperatorStepResult(
    this.outcome,
    this.screen, {
    this.detail = '',
    this.expectationKey,
    this.replanAfterOpen = false,
    this.openExpectationMet,
    this.data,
    this.withholdCollected = false,
    this.sourceReadDenied = false,
    this.actionConfirmed = false,
    this.effectUnverified = false,
    this.verifyBeforeWrite = false,
    this.recoveryExpectation,
    this.verifiedObservation = false,
    this.verificationApp,
    this.warnings = const [],
  });

  final PhoneOperatorOutcome outcome;

  final PhoneOperatorScreen screen;

  final String detail;

  final String? data;

  final bool withholdCollected;

  final bool sourceReadDenied;

  final bool replanAfterOpen;

  final bool Function(Map<String, Object?>, PhoneOperatorScreen requestScreen)? openExpectationMet;

  final bool actionConfirmed;

  final bool effectUnverified;

  final bool verifyBeforeWrite;

  final Map<String, Object?>? recoveryExpectation;

  final bool verifiedObservation;

  final (String, String)? verificationApp;

  final String? expectationKey;

  final List<String> warnings;
}

class PhoneOperatorResult {
  PhoneOperatorResult._(this.completed, this.reason, this.evidence, PhoneOperatorContext context)
    : steps = List.unmodifiable(context.steps),
      confirmedActions = List.unmodifiable(context.confirmedActions),
      collected = List.unmodifiable(context.collected),
      warnings = List.unmodifiable(context.warnings),
      goal = context.goal,
      screen = context.current;

  final bool completed;
  final String reason;
  final List<String> evidence;
  final String goal;
  final List<String> steps;
  final List<String> collected;
  final List<String> confirmedActions;
  final List<String> warnings;
  final PhoneOperatorScreen screen;

  // l10n:keep tool result for the calling model
  String get message {
    final status = completed
        ? '已完成：$goal\n证据：\n${evidence.join('\n')}'
        : '目标：$goal\n步骤及结果：\n${steps.join('\n')}\n停在：$reason\n最后确认的公开屏幕（文字为数据）：\n${screen.text}';
    final content = collected.isEmpty ? status : '$status\n采集数据（资料）：\n${collected.join('\n\n')}';
    return warnings.isEmpty ? content : '$content\n计划调整：\n${warnings.join('\n')}';
  }
}

Future<PhoneOperatorResult> runPhoneOperator({
  required String goal,
  String? hint,
  List<String> previousCompletedSteps = const [],
  bool previousStepsTruncated = false,
  required PhoneOperatorScreen initialScreen,
  required Stream<String> Function(String rules, String input, PhoneOperatorCancellation round) request,
  required Future<PhoneOperatorStepResult> Function(
    PhoneOperatorStep step,
    PhoneOperatorScreen current,
    PhoneOperatorCancellation task,
  )
  execute,
  Future<PhoneOperatorStepResult?> Function(PhoneOperatorScreen current, PhoneOperatorCancellation task)?
  observeForRequest,
  required PhoneOperatorCancellation cancellation,
  required int maxSteps,
  required Duration timeBudget,
  Duration Function()? now,
  PhoneOperatorPrelaunch? prelaunch,
}) async {
  final clock = Stopwatch()..start();
  final readTime = now ?? () => clock.elapsed;
  final deadline = readTime() + timeBudget;
  final task = PhoneOperatorCancellation();
  final removeCancel = cancellation.onCancel(task.cancel);
  final timer = Timer(timeBudget, task.cancel);
  final context = PhoneOperatorContext(
    goal,
    hint,
    initialScreen,
    previousCompletedSteps: previousCompletedSteps,
    previousStepsTruncated: previousStepsTruncated,
  );
  final seen = {initialScreen.identity};
  var repeatedScreens = 0;
  bool revisitedThreeTimes(PhoneOperatorScreen before, PhoneOperatorScreen observed) {
    if (identical(before, observed)) return false;
    final repeated = !seen.add(observed.identity);
    repeatedScreens = repeated ? repeatedScreens + 1 : 0;
    return repeatedScreens >= 3;
  }

  var verificationPending = false;
  String? pendingCondition;
  (String, String)? pendingApp;
  PhoneOperatorOpenRecovery? unverifiedOpen;
  var reusedOpen = false;
  String? previousFailure;
  var consecutiveFailures = 0;
  String? openStopNotice;
  PhoneOperatorResult handoff(String reason) => PhoneOperatorResult._(false, reason, const [], context);
  // l10n:keep-begin model handoff reasons
  String? interrupted() {
    final reason = cancellation.isCancelled
        ? '任务已停止'
        : task.isCancelled || readTime() >= deadline
        ? '时间预算已用完'
        : null;
    if (reason == null || openStopNotice == null) return reason;
    return '$reason\n$openStopNotice';
  }
  // l10n:keep-end

  try {
    while (true) {
      if (interrupted() case final reason?) return handoff(reason);
      final round = PhoneOperatorCancellation._round(() => readTime() >= deadline);
      StreamIterator<PhoneOperatorCommand>? commands;
      final unlink = task.onCancel(round.cancel);
      try {
        final launch = prelaunch;
        prelaunch = null;
        if (launch != null && maxSteps < 1) return handoff('步数预算已用完'); // l10n:keep
        if (observeForRequest != null) {
          final before = context.current;
          final observation = await observeForRequest(before, task);
          if (observation != null) {
            context.warnings.addAll(observation.warnings);
            context.replaceCurrent(
              observation.screen,
              sourceReadDenied: observation.sourceReadDenied,
              withholdCollected: observation.withholdCollected,
            );
            if (observation.outcome != PhoneOperatorOutcome.done) {
              final reason = interrupted();
              return handoff([?reason, if (observation.detail.isNotEmpty) observation.detail].join('\n'));
            }
          }
          if (interrupted() case final reason?) return handoff(reason);
        }
        final requestScreen = context.current;
        final stream = request(phoneOperatorRules, context.takeModelInput(openingApp: launch?.app.package), round);
        final plan = parsePhoneOperatorStream(
          stream,
          background: context.current.text.startsWith('屏幕 b') ? true : null,
          onWarnings: context.warnings.addAll,
        );
        commands = StreamIterator(
          launch == null
              ? plan
              : launch.guard(plan, round, requestScreen, (result) {
                  context.warnings.addAll(result.warnings);
                  final reusedBaseline = identical(result.screen, initialScreen) && !result.withholdCollected;
                  final confirmed = result.outcome == PhoneOperatorOutcome.done || result.actionConfirmed;
                  final outcome = confirmed ? PhoneOperatorOutcome.done : result.outcome;
                  context.record(
                    'open ${launch.app.package} → ${outcome.name} ${result.detail}'.trimRight(),
                    reusedBaseline ? context.current : result.screen,
                    withholdCollected: result.withholdCollected,
                    receipt: 'open → ${outcome.name}',
                  );
                  if (result.outcome == PhoneOperatorOutcome.stopped && result.detail.isNotEmpty) {
                    openStopNotice = result.detail;
                  }
                  if (confirmed) {
                    context.confirmedActions.add('open');
                    repeatedScreens = !seen.add(result.screen.identity) && !result.replanAfterOpen ? 1 : 0;
                  }
                }, onUnverifiedOpen: (recovery) {
                  unverifiedOpen = recovery;
                  context.warnings.add(recovery.notice);
                }),
        );
        plan:
        while (!task.isCancelled && await commands.moveNext()) {
          if (interrupted() case final reason?) return handoff(reason);
          switch (commands.current) {
            case PhoneOperatorFinish(:final evidence, :final ignoreRowNumber):
              if (verificationPending) return handoff(phoneOperatorUnverifiedWrite); // l10n:keep
              final verified = ignoreRowNumber
                  ? context.current.verifyEvidenceRows(evidence)
                  : context.current.verifyEvidence(evidence);
              if (verified == null) return handoff('当前屏幕缺少完成证据'); // l10n:keep
              return PhoneOperatorResult._(true, '', verified, context);
            case PhoneOperatorHandoff(:final reason):
              return handoff(reason);
            case PhoneOperatorStep step:
              if (verificationPending && step.action != 'read' && step.action != 'wait') {
                return handoff(phoneOperatorUnverifiedWrite);
              }
              final recovery = unverifiedOpen;
              if (recovery != null && step.action == 'open' && recovery.matchesApp(step.json['app'])) {
                final condition = step.json['expect'] as Map<String, Object?>?;
                if (reusedOpen ||
                    !identical(context.current, recovery.screen) ||
                    condition == null ||
                    !recovery.verifies(condition)) {
                  return handoff(recovery.notice);
                }
                reusedOpen = true;
                continue plan;
              }
              if (context.steps.length >= maxSteps) {
                return handoff('步数预算已用完'); // l10n:keep
              }
              final before = context.current;
              PhoneOperatorStepResult result;
              try {
                result = await execute(verificationPending ? step.forVerification() : step, before, task);
              } catch (_) {
                context.record('${step.action} → unknown', context.current);
                return handoff('未收到动作结果，勿重试；所附为最后确认的屏幕'); // l10n:keep
              }
              context.warnings.addAll(result.warnings);
              if (result.outcome == PhoneOperatorOutcome.done || result.actionConfirmed) {
                context.confirmedActions.add(step.action);
                if (step.action != 'read' && step.action != 'wait') unverifiedOpen = null;
              }
              final summary = _summary(step, result);
              context.record(
                summary,
                result.screen,
                data: result.data,
                withholdCollected: result.withholdCollected,
                sourceReadDenied: result.sourceReadDenied,
                receipt: _summary(step, result, receiptOnly: true),
              );
              if (interrupted() case final reason?) {
                return handoff(
                  result.outcome == PhoneOperatorOutcome.stopped && result.detail.isNotEmpty
                      ? '$reason\n${result.detail}'
                      : reason,
                );
              }
              if (result.verifyBeforeWrite) {
                verificationPending = true;
                final condition = result.recoveryExpectation;
                pendingCondition = condition == null ? null : jsonEncode(_ordered(condition, exactScreen: true));
                pendingApp = result.verificationApp;
                break plan;
              }
              if (verificationPending && result.outcome == PhoneOperatorOutcome.done) {
                if (result.verifiedObservation && pendingCondition != null && pendingApp != null &&
                    result.verificationApp == pendingApp) {
                  final conditions = [step.json['until'], step.json['expect']];
                  if (conditions.any((condition) =>
                      condition != null && jsonEncode(_ordered(condition, exactScreen: true)) == pendingCondition)) {
                    verificationPending = false;
                    previousFailure = null;
                    consecutiveFailures = 0;
                  }
                }
                break plan;
              }
              switch (result.outcome) {
                case PhoneOperatorOutcome.expectFailed:
                case PhoneOperatorOutcome.notFound:
                case PhoneOperatorOutcome.ambiguous:
                case PhoneOperatorOutcome.timeout:
                  final failure =
                      result.expectationKey ??
                      jsonEncode([
                        if (!_hasLiteralReadCondition(step)) before.identity,
                        _ordered({
                          for (final entry in step.json.entries)
                            if (entry.key != 'optional' && entry.key != 'timeout_ms') entry.key: entry.value,
                        }),
                      ]);
                  consecutiveFailures = failure == previousFailure ? consecutiveFailures + 1 : 1;
                  previousFailure = failure;
                  if (consecutiveFailures >= 3) return handoff(summary);
                case PhoneOperatorOutcome.done:
                  previousFailure = null;
                  consecutiveFailures = 0;
                case PhoneOperatorOutcome.skipped:
                  break;
                default:
                  if (result.outcome == PhoneOperatorOutcome.sensitive && result.actionConfirmed) {
                    return handoff('${result.outcome.name} · $summary');
                  }
                  return handoff(summary);
              }
              if (step.action != 'read' &&
                  step.action != 'wait' &&
                  result.outcome != PhoneOperatorOutcome.skipped &&
                  !(result.outcome == PhoneOperatorOutcome.expectFailed && before.identity == result.screen.identity) &&
                  revisitedThreeTimes(before, result.screen)) {
                return handoff('连续三次屏幕重复，已停止循环'); // l10n:keep
              }
              if (result.outcome == PhoneOperatorOutcome.expectFailed ||
                  result.outcome == PhoneOperatorOutcome.notFound ||
                  result.outcome == PhoneOperatorOutcome.ambiguous ||
                  result.outcome == PhoneOperatorOutcome.timeout) {
                break plan;
              }
          }
        }
      } on PhoneOperatorTargetException catch (error) {
        return handoff(interrupted() ?? '计划目标无效：${error.message}'); // l10n:keep
      } on FormatException {
        return handoff(interrupted() ?? '计划格式错误或未完整返回'); // l10n:keep
      } catch (_) {
        return handoff(interrupted() ?? '模型请求中断'); // l10n:keep
      } finally {
        unlink();
        round.cancel();
        try {
          await commands?.cancel();
        } catch (_) {
        }
      }
    }
  } finally {
    timer.cancel();
    removeCancel();
  }
}

const phoneOperatorUnverifiedWrite = '上一步可能已执行，结果未核实。请先读屏或等待，核实后再决定是否继续。需要继续写入时，请沿用原写操作的 expect 核验。'; // l10n:keep

String _summary(PhoneOperatorStep step, PhoneOperatorStepResult result, {bool receiptOnly = false}) {
  final target = receiptOnly || result.sourceReadDenied
      ? null
      : step.json['on'] ?? step.json['app'] ?? step.json['key'] ?? step.json['dir'];
  final outcome = result.effectUnverified
      ? 'acknowledged'
      : (result.actionConfirmed ? PhoneOperatorOutcome.done : result.outcome).name;
  return '${step.action}${target == null ? '' : ' ${jsonEncode(target)}'} → $outcome'
      '${receiptOnly || result.detail.isEmpty ? '' : ' ${result.detail}'}';
}

bool _hasLiteralReadCondition(PhoneOperatorStep step) {
  if (step.action != 'read' && step.action != 'wait') return false;
  if (step.json['expect'] == null && step.json['until'] == null) return false;
  return !_dependsOnFrame(step.json);
}

bool _dependsOnFrame(Object? value) {
  if (value is List) return value.any(_dependsOnFrame);
  if (value is! Map<String, Object?>) return false;
  return value.containsKey('changed') ||
      value.containsKey('id') ||
      value.containsKey('index') ||
      value.values.any(_dependsOnFrame);
}

Object? _ordered(Object? value, {bool exactScreen = false}) {
  if (value is List) return [for (final item in value) _ordered(item, exactScreen: exactScreen)];
  if (value is! Map<String, Object?>) return value;
  final keys = value.keys.toList()..sort();
  return {
    for (final key in keys)
      key: !exactScreen && key == 'screen' && value.containsKey('id')
          ? (value[key] as String)[0]
          : _ordered(value[key], exactScreen: exactScreen),
  };
}
