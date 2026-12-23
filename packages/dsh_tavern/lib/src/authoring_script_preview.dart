import 'authoring.dart';
import 'authoring_preview.dart';
import 'authoring_render.dart' show TavernAuthoringCaptureReader, TavernAuthoringCapturedResource;
import 'scripts.dart';

enum TavernAuthoringCallbackStatus { completed, unsupported, cancelled, failed }

enum TavernAuthoringRuntimeOperation {
  getVariables,
  replaceVariables,
  mutateVariables,
  injectPrompts,
  uninjectPrompts,
  releaseInjectionLease,
  listInjections,
}

final class TavernAuthoringLifecycleSource {
  TavernAuthoringLifecycleSource({
    required this.contextId,
    required this.instanceId,
    required this.manifestVersion,
    required Set<String> handlers,
  }) : handlers = Set.unmodifiable(handlers);
  final String contextId, instanceId, manifestVersion;
  final Set<String> handlers;
}

final class TavernAuthoringFilterSource {
  const TavernAuthoringFilterSource({required this.ref, required this.sourceVersion});
  final TavernScriptCallbackRef ref;
  final String sourceVersion;
}

final class TavernAuthoringScriptBinding {
  TavernAuthoringScriptBinding({
    required this.hostEpoch,
    required List<TavernAuthoringLifecycleSource> lifecycleSources,
    required List<TavernAuthoringFilterSource> filterSources,
    required Set<TavernAuthoringRuntimeOperation> runtimeOperations,
  }) : lifecycleSources = List.unmodifiable(lifecycleSources),
       filterSources = List.unmodifiable(filterSources),
       runtimeOperations = Set.unmodifiable(runtimeOperations);
  final String hostEpoch;
  final List<TavernAuthoringLifecycleSource> lifecycleSources;
  final List<TavernAuthoringFilterSource> filterSources;
  final Set<TavernAuthoringRuntimeOperation> runtimeOperations;
}

final class TavernAuthoringPromptHostCapture {
  TavernAuthoringPromptHostCapture({
    required this.request,
    required this.captureId,
    required List<TavernScriptContext> contexts,
    required this.workspace,
    required Map<String, TavernAuthoringCapturedResource> resources,
    required this.reader,
  }) : contexts = List.unmodifiable(contexts),
       resources = Map.unmodifiable(resources);
  final TavernAuthoringPromptRequest request;
  final String captureId;
  final List<TavernScriptContext> contexts;
  final Map<String, Object?> workspace;
  final Map<String, TavernAuthoringCapturedResource> resources;
  final TavernAuthoringCaptureReader reader;
}

abstract interface class TavernAuthoringPromptRuntime {
  Future<TavernVariableSnapshot> getVariables(TavernVariableTarget target);
  Future<TavernVariableSnapshot> replaceVariables(
    TavernVariableTarget target,
    TavernJsonObject value, {
    String? expectedVersion,
  });
  Future<TavernVariableMutation> mutateVariables(
    TavernVariableTarget target,
    List<TavernVariableChange> changes, {
    String? expectedVersion,
  });
  Future<TavernScriptInjectionLease> injectPrompts(List<TavernScriptInjection> prompts, {bool once = false});
  Future<void> uninjectPrompts(List<String> ids);
  Future<void> releaseInjectionLease(String leaseId);
  Future<List<TavernScriptInjectionView>> listInjections();
}

final class TavernAuthoringPreparationRequest {
  const TavernAuthoringPreparationRequest({
    required this.requestId,
    required this.captureId,
    required this.invocationId,
    required this.context,
    required this.lifecycle,
    required this.runtime,
  });
  final String requestId, captureId, invocationId, lifecycle;
  final TavernScriptContext context;
  final TavernAuthoringPromptRuntime runtime;
}

final class TavernAuthoringPreparationResult {
  TavernAuthoringPreparationResult({
    required this.requestId,
    required this.captureId,
    required this.invocationId,
    required this.contextId,
    required this.instanceId,
    required this.lifecycle,
    required this.status,
    List<TavernAuthoringIssue> issues = const [],
  }) : issues = List.unmodifiable(issues);
  final String requestId, captureId, invocationId, contextId, instanceId, lifecycle;
  final TavernAuthoringCallbackStatus status;
  final List<TavernAuthoringIssue> issues;
}

final class TavernAuthoringFilterRequest {
  const TavernAuthoringFilterRequest({
    required this.requestId,
    required this.captureId,
    required this.invocationId,
    required this.ref,
    required this.runtime,
  });
  final String requestId, captureId, invocationId;
  final TavernScriptCallbackRef ref;
  final TavernAuthoringPromptRuntime runtime;
  String get kind => 'filter';
  List<Object?> get args => const [];
}

final class TavernAuthoringFilterResult {
  TavernAuthoringFilterResult({
    required this.requestId,
    required this.captureId,
    required this.invocationId,
    required this.ref,
    required this.status,
    this.value,
    List<TavernAuthoringIssue> issues = const [],
  }) : issues = List.unmodifiable(issues);
  final String requestId, captureId, invocationId;
  final TavernScriptCallbackRef ref;
  final TavernAuthoringCallbackStatus status;
  final bool? value;
  final List<TavernAuthoringIssue> issues;
}

abstract interface class TavernAuthoringPromptHost {
  Future<TavernAuthoringPromptSession> openPromptPreview(
    TavernAuthoringPromptHostCapture capture,
    TavernScriptCancellation cancellation,
  );
}

abstract interface class TavernAuthoringPromptSession {
  TavernAuthoringScriptBinding get binding;

  TavernScriptCancellation get sourceInvalidated;
  Future<TavernAuthoringPreparationResult> prepare(TavernAuthoringPreparationRequest request);
  Future<TavernAuthoringFilterResult> filter(TavernAuthoringFilterRequest request);

  Future<void> close();
}
