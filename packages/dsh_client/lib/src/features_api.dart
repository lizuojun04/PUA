library;

import 'dart:async';

import 'errors.dart';
import 'json.dart';
import 'mux.dart';
import 'session_api.dart';


class ScheduleTask {
  const ScheduleTask({
    required this.id,
    required this.sessionId,
    required this.kind,
    required this.title,
    required this.prompt,
    required this.active,
    required this.record,
    this.scheduledAt,
    this.afterSeconds,
    this.everySeconds,
    this.time,
    this.timeZone,
    this.weekdays = const [],
    this.expression,
    this.lastDeliveredAt,
    this.lastDeliveryTargetSessionId,
    this.target,
    this.involvedSessionIds = const [],
    this.status,
    this.updatedAt,
  });

  static ScheduleTask? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final id = asString(map['id']);
    final target = asMap(map['target']);
    final targetKind = asString(target?['kind']);
    if (target != null && !const {'session', 'new_once', 'new'}.contains(targetKind)) return null;
    final sessionId = target == null
        ? asString(map['sessionId'])
        : targetKind == 'session'
        ? asString(target['sessionId'])
        : null;
    if (id == null || id.isEmpty || (target == null && sessionId == null)) return null;
    final prompt = asString(map['prompt']) ?? '';
    final title = asString(map['title'])?.trim();
    final last = asMap(map['lastDelivery']);
    final record = Map<String, Object?>.of(map)
      ..remove('sessionId')
      ..remove('status')
      ..remove('lastDelivery');
    return ScheduleTask(
      id: id,
      sessionId: sessionId,
      kind: asString(map['kind']) ?? 'at',
      title: title == null || title.isEmpty ? prompt.split('\n').first.trim() : title,
      prompt: prompt,
      active: target == null ? map['status'] != 'inactive' : map['status'] == 'active',
      target: target == null ? null : Map.unmodifiable(target),
      involvedSessionIds: [for (final id in asListOrEmpty(map['involvedSessionIds'])) ?asString(id)],
      status: asString(map['status']),
      updatedAt: asString(map['updatedAt']),
      record: Map.unmodifiable(record),
      scheduledAt: DateTime.tryParse(asString(map['scheduledAt']) ?? ''),
      afterSeconds: asInt(map['afterSeconds']),
      everySeconds: asInt(map['everySeconds']),
      time: asString(map['time']),
      timeZone: asString(map['timeZone']),
      weekdays: [for (final d in asListOrEmpty(map['weekdays'])) ?asInt(d)],
      expression: asString(map['expression']),
      lastDeliveredAt: DateTime.tryParse(asString(last?['deliveredAt']) ?? ''),
      lastDeliveryTargetSessionId: asString(last?['targetSessionId']),
    );
  }

  final String id;

  final String? sessionId;
  final Map<String, Object?>? target;
  final List<String> involvedSessionIds;
  final String? status;
  final String? updatedAt;

  bool get usesTargetProtocol => target != null;

  final String kind;
  final String title;
  final String prompt;

  final bool active;

  final DateTime? scheduledAt;
  final int? afterSeconds;
  final int? everySeconds;

  final String? time;
  final String? timeZone;

  final List<int> weekdays;

  final String? expression;
  final DateTime? lastDeliveredAt;

  final String? lastDeliveryTargetSessionId;

  final Map<String, Object?> record;

  bool get recurring => const {'every', 'daily', 'weekly', 'cron', 'rrule'}.contains(kind);
}

class ScheduleRun {
  const ScheduleRun({required this.scheduledAt, required this.deliveredAt, this.prompt, this.targetSessionId});

  final DateTime? scheduledAt;
  final DateTime? deliveredAt;

  final String? targetSessionId;

  final String? prompt;
}

class ScheduleHistory {
  const ScheduleHistory({
    this.runs = const [],
    this.nextBefore,
    this.pruned = false,
    this.retentionDays,
    this.retentionRecords,
    this.missing,
  });

  final List<ScheduleRun> runs;

  final String? nextBefore;

  final bool pruned;
  final int? retentionDays;
  final int? retentionRecords;

  final String? missing;
}

class ScheduleUpdate {
  const ScheduleUpdate({required this.updated, this.task, this.code, this.message});

  final bool updated;
  final ScheduleTask? task;

  final String? code;
  final String? message;
}


class JobInfo {
  const JobInfo({
    required this.id,
    required this.kind,
    required this.label,
    required this.status,
    this.progress,
    this.detail,
    this.startedAt,
    this.finishedAt,
    this.outputBytes = 0,
  });

  static JobInfo? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null) return null;
    return JobInfo(
      id: id,
      kind: asString(map['kind']) ?? 'bash',
      label: asString(map['label']) ?? id,
      status: asString(map['status']) ?? 'running',
      progress: asString(map['progress']),
      detail: asString(map['detail']),
      startedAt: asEpochMs(map['startedAt']),
      finishedAt: asEpochMs(map['finishedAt']),
      outputBytes: asInt(asMap(map['output'])?['total']) ?? 0,
    );
  }

  final String id;
  final String kind;

  final String label;

  final String status;
  final String? progress;
  final String? detail;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final int outputBytes;

  bool get live => status == 'running' || status == 'stopping';
}

sealed class JobFrame {
  const JobFrame();

  static JobFrame? fromJson(Object? json) {
    final map = asMap(json);
    switch (asString(map?['type'])) {
      case 'opened':
        final job = JobInfo.fromJson(map!['job']);
        return job == null ? null : JobOpened(job);
      case 'output':
        return JobOutput([
          for (final c in asListOrEmpty(map!['chunks']))
            if (asMap(c) case final chunk?)
              JobChunk(
                text: asString(chunk['text']) ?? '',
                channel: asString(chunk['channel']),
                gapBefore: chunk['gapBefore'] == true,
              ),
        ], lossy: map['lossy'] == true);
      case 'status':
        final job = JobInfo.fromJson(map!['job']);
        return job == null ? null : JobStatusChanged(job);
    }
    return null;
  }
}

final class JobOpened extends JobFrame {
  const JobOpened(this.job);
  final JobInfo job;
}

final class JobOutput extends JobFrame {
  const JobOutput(this.chunks, {this.lossy = false});
  final List<JobChunk> chunks;

  final bool lossy;
}

final class JobStatusChanged extends JobFrame {
  const JobStatusChanged(this.job);
  final JobInfo job;
}

class JobChunk {
  const JobChunk({required this.text, this.channel, this.gapBefore = false});
  final String text;

  final String? channel;

  final bool gapBefore;
}


class SkillInfo {
  const SkillInfo({
    required this.name,
    required this.description,
    this.whenToUse,
    this.path,
    this.modelInvocable = true,
  });

  final String name;
  final String description;
  final String? whenToUse;

  final String? path;

  final bool modelInvocable;
}

class AgentPresetInfo {
  const AgentPresetInfo({
    required this.id,
    this.isDefault = false,
    this.name,
    this.description,
    this.broken,
    this.order,
  });

  final String id;

  final bool isDefault;
  final String? name;
  final String? description;

  final String? broken;
  final int? order;
}

class AgentPresetDocument {
  const AgentPresetDocument({required this.id, required this.content, this.name, this.description});

  final String id;
  final String content;
  final String? name;
  final String? description;
}

class SettingsSection {
  const SettingsSection({
    required this.ns,
    required this.value,
    required this.revision,
    this.writable = true,
    this.user,
    this.base,
  });

  factory SettingsSection.fromView(String ns, Object? view, {bool writable = true}) {
    final map = asMapOrEmpty(view);
    return SettingsSection(
      ns: ns,
      value: asMapOrEmpty(map['value']),
      revision: asInt(map['revision']) ?? 0,
      writable: writable,
      user: asMap(map['user']),
      base: asMap(map['base']),
    );
  }

  final String ns;

  final Map<String, Object?> value;
  final int revision;

  final bool writable;

  final Map<String, Object?>? user;

  final Map<String, Object?>? base;
}

class SettingsOp {
  const SettingsOp.set(this.path, this.value) : op = 'set';
  const SettingsOp.unset(this.path) : op = 'unset', value = null;

  final String op;
  final List<String> path;
  final Object? value;

  Map<String, Object?> toJson() => {'op': op, 'path': path, if (op == 'set') 'value': value};
}

extension FeaturesApi on DshClient {

  Future<List<ScheduleTask>> scheduleCatalog() async => [
    for (final entry in asListOrEmpty(await rpc.call('schedule/catalog'))) ?ScheduleTask.fromJson(entry),
  ];

  Future<ScheduleHistory> scheduleHistory(ScheduleTask task, {int limit = 20, String? before}) async {
    final value = asMapOrEmpty(
      await rpc.call('schedule/history', {
        'request': {
          if (!task.usesTargetProtocol) 'sessionId': task.sessionId,
          'id': task.id,
          'limit': limit,
          'before': ?before,
        },
      }),
    );
    final code = asString(value['code']);
    if (code != null) return ScheduleHistory(missing: code);
    final retention = asMap(value['retention']);
    return ScheduleHistory(
      runs: [
        for (final r in asListOrEmpty(value['records']))
          if (asMap(r) case final run?)
            ScheduleRun(
              scheduledAt: DateTime.tryParse(asString(run['scheduledAt']) ?? ''),
              deliveredAt: DateTime.tryParse(asString(run['deliveredAt']) ?? ''),
              prompt: asString(run['prompt']),
              targetSessionId: asString(run['targetSessionId']),
            ),
      ],
      nextBefore: asString(value['nextBefore']),
      pruned: value['earlierRecordsPruned'] == true,
      retentionDays: asInt(retention?['days']),
      retentionRecords: asInt(retention?['records']),
    );
  }

  Future<ScheduleUpdate> updateSchedule(ScheduleTask task, {String? title, String? prompt}) async {
    if (task.usesTargetProtocol) return updateTargetSchedule(task, {'title': ?title, 'prompt': ?prompt});
    final value = asMapOrEmpty(
      await rpc.call('schedule/update', {
        'request': {
          'sessionId': task.sessionId,
          'id': task.id,
          'expected': task.record,
          'title': ?title,
          'prompt': ?prompt,
        },
      }),
    );
    final record = asMap(value['record']);
    if (value['updated'] == true || (record != null && value['code'] == null)) {
      return ScheduleUpdate(
        updated: value['updated'] == true,
        task: record == null
            ? null
            : ScheduleTask.fromJson({
                ...record,
                'sessionId': task.sessionId,
                'status': task.active ? 'active' : 'inactive',
              }),
      );
    }
    return ScheduleUpdate(updated: false, code: asString(value['code']), message: asString(value['message']));
  }

  Future<bool> deleteSchedule(ScheduleTask task) async {
    if (task.usesTargetProtocol) {
      final value = asMapOrEmpty(
        await rpc.call('schedule/edit', {
          'request': {'id': task.id, 'action': 'delete', 'expectedUpdatedAt': task.updatedAt},
        }),
      );
      final code = asString(value['code']);
      if (code != null && code != 'schedule_not_found') throw DshRemoteException(code, code);
      return value['deleted'] == true;
    }
    final value = asMapOrEmpty(
      await rpc.call('schedule/delete', {
        'request': {'sessionId': task.sessionId, 'id': task.id},
      }),
    );
    return value['deleted'] == true;
  }

  Future<ScheduleUpdate> updateTargetSchedule(ScheduleTask task, Map<String, Object?> patch) async {
    final value = asMapOrEmpty(
      await rpc.call('schedule/edit', {
        'request': {'id': task.id, 'action': 'update', 'patch': patch, 'expectedUpdatedAt': task.updatedAt},
      }),
    );
    final code = asString(value['code']);
    return ScheduleUpdate(
      updated: code == null && value['id'] == task.id,
      task: code == null ? ScheduleTask.fromJson(value) : null,
      code: code,
      message: asString(value['message']),
    );
  }

  Future<ScheduleTask?> runScheduledTask(ScheduleTask task, {String? timeZone}) async {
    if (!task.usesTargetProtocol) {
      await prompt(task.sessionId!, task.prompt, mode: PromptMode.queue, timeZone: timeZone);
      return null;
    }
    final value = asMapOrEmpty(
      await rpc.call('schedule/run', {
        'request': {'id': task.id},
      }),
    );
    final code = asString(value['code']);
    if (code != null) throw DshRemoteException(code, code);
    return ScheduleTask.fromJson(value);
  }


  Stream<List<JobInfo>> watchJobs(String sessionId) => _items('job/list', {
    'request': {'sessionId': sessionId},
  }).map((item) => [for (final j in asListOrEmpty(asMap(item)?['jobs'])) ?JobInfo.fromJson(j)]);

  Stream<JobFrame> followJob(String sessionId, String jobId, {int? from}) => _items('job/follow', {
    'request': {'sessionId': sessionId, 'jobId': jobId, 'from': ?from},
  }).map(JobFrame.fromJson).where((f) => f != null).cast<JobFrame>();

  Future<bool> killJob(String sessionId, String jobId) async {
    final value = asMapOrEmpty(
      await rpc.call('job/kill', {
        'request': {'sessionId': sessionId, 'jobId': jobId},
      }),
    );
    return switch (value['outcome']) {
      'requested' => true,
      'already-finished' => false,
      _ => throw const DshProtocolException('job/kill: invalid outcome'),
    };
  }


  Future<List<SkillInfo>> listSkills(String sessionId) async {
    final value = asMapOrEmpty(
      await rpc.call('skills/list', {
        'request': {'sessionId': sessionId},
      }),
    );
    return [
      for (final s in asListOrEmpty(value['skills']))
        if (asMap(s) case final skill? when asString(skill['name'])?.isNotEmpty ?? false)
          SkillInfo(
            name: asString(skill['name'])!,
            description: asString(skill['description']) ?? '',
            whenToUse: asString(skill['whenToUse']),
            path: asString(skill['path']),
            modelInvocable: skill['modelInvocable'] != false,
          ),
    ];
  }


  Future<List<AgentPresetInfo>> listAgentPresets() async {
    final value = asMapOrEmpty(await rpc.call('agentPresets/list'));
    final presets = [
      for (final p in asListOrEmpty(value['presets']))
        if (asMap(p) case final preset? when asString(preset['id']) != null)
          AgentPresetInfo(
            id: asString(preset['id'])!,
            isDefault: preset['isDefault'] == true,
            name: asString(preset['name']),
            description: asString(preset['description']),
            broken: asString(preset['broken']),
            order: asInt(preset['order']),
          ),
    ];
    return presets;
  }

  Future<AgentPresetDocument> readAgentPreset(String id) async {
    final value = asMapOrEmpty(await rpc.call('agentPresets/read', {'agentPreset': id}));
    return AgentPresetDocument(
      id: asString(value['agentPreset']) ?? id,
      content: asString(value['content']) ?? '',
      name: asString(value['name']),
      description: asString(value['description']),
    );
  }

  Future<void> setDefaultAgentPreset(String id) async {
    final section = await settingsSection('agent-preset-registry');
    await rpc.call('settings/update', {
      'ns': 'agent-preset-registry',
      'patch': {'selectedDefault': id},
      'expectedRevision': ?section?.revision,
    });
  }


  Future<SettingsSection?> settingsSection(String ns) async {
    final value = asMapOrEmpty(await rpc.call('settings/describe'));
    final writable = value['writable'] != false;
    for (final n in asListOrEmpty(value['namespaces'])) {
      final map = asMap(n);
      if (map == null || map['ns'] != ns) continue;
      return SettingsSection.fromView(ns, map, writable: writable);
    }
    return null;
  }

  Future<SettingsSection> setSetting(String ns, List<String> path, Object? value, {int? expectedRevision}) =>
      mutateSettings(ns, [SettingsOp.set(path, value)], expectedRevision: expectedRevision);

  Future<SettingsSection> mutateSettings(String ns, List<SettingsOp> ops, {int? expectedRevision}) async {
    final result = await rpc.call('settings/mutate', {
      'ns': ns,
      'ops': [for (final op in ops) op.toJson()],
      'expectedRevision': ?expectedRevision,
    });
    return SettingsSection.fromView(ns, result);
  }


  Stream<Object?> _items(String endpoint, Map<String, Object?> args) {
    late final StreamController<Object?> out;
    StreamSubscription<Object?>? sub;
    MuxReadyWait? readyWait;
    var cancelled = false;
    out = StreamController<Object?>(
      onListen: () async {
        try {
          final waiting = readyWait = mux.waitReady();
          if (cancelled) waiting.cancel();
          final generation = await waiting.future;
          if (generation == null || cancelled || out.isClosed) return;
          final stream = mux.open(endpoint, args);
          sub = stream.items.listen(out.add, onError: out.addError, onDone: out.close);
        } on Object catch (error) {
          if (!cancelled && !out.isClosed) out.addError(error);
          await out.close();
          return;
        } finally {
          readyWait = null;
        }
      },
      onCancel: () async {
        cancelled = true;
        readyWait?.cancel();
        readyWait = null;
        await sub?.cancel();
      },
    );
    return out.stream;
  }
}
