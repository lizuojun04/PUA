import '../l10n/l10n.dart';

enum SessionTab {
  trajectory,
  changes,
  files,
  progress,
  context,
  subagents,

  jobs,

  plugins;

  String get label => switch (this) {
    SessionTab.trajectory => appL10n.hubTabTrajectory,
    SessionTab.changes => appL10n.hubTabChanges,
    SessionTab.files => appL10n.hubTabFiles,
    SessionTab.progress => appL10n.hubTabProgress,
    SessionTab.context => appL10n.hubTabContext,
    SessionTab.subagents => appL10n.hubTabSubagents,
    SessionTab.jobs => appL10n.hubTabJobs,
    SessionTab.plugins => appL10n.hubPlugins,
  };
}
