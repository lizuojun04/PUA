import '../../l10n/l10n.dart';
import '../../workshop/workshop_models.dart';
import '../common/status_chip.dart' show StatusTone;

String workshopStatusLabel(L10n l10n, WorkshopSubmissionStatus status) => switch (status) {
  WorkshopSubmissionStatus.pending => l10n.workshopMineStatusPending,
  WorkshopSubmissionStatus.approved => l10n.workshopMineStatusApproved,
  WorkshopSubmissionStatus.rejected => l10n.workshopMineStatusRejected,
  WorkshopSubmissionStatus.withdrawn => l10n.workshopMineStatusWithdrawn,
  WorkshopSubmissionStatus.draft => l10n.workshopMineStatusDraft,
};

StatusTone workshopStatusTone(WorkshopSubmissionStatus status) => switch (status) {
  WorkshopSubmissionStatus.pending => StatusTone.warn,
  WorkshopSubmissionStatus.approved => StatusTone.ok,
  WorkshopSubmissionStatus.rejected => StatusTone.error,
  WorkshopSubmissionStatus.withdrawn || WorkshopSubmissionStatus.draft => StatusTone.idle,
};

String workshopStatusAbout(L10n l10n, WorkshopSubmissionStatus status) => switch (status) {
  WorkshopSubmissionStatus.pending => l10n.workshopMineAboutPending,
  WorkshopSubmissionStatus.approved => l10n.workshopMineAboutApproved,
  WorkshopSubmissionStatus.rejected => l10n.workshopMineAboutRejected,
  WorkshopSubmissionStatus.withdrawn => l10n.workshopMineAboutWithdrawn,
  WorkshopSubmissionStatus.draft => l10n.workshopMineAboutDraft,
};

String workshopStamp(DateTime at) {
  final t = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

const workshopReasonLimit = 2000;

String? workshopReasonProblem(L10n l10n, String text) {
  if (workshopText(text, workshopReasonLimit)) return null;
  if (text.trim().isEmpty) return l10n.workshopMineReasonEmpty;
  if (text.runes.length > workshopReasonLimit) return l10n.workshopMineReasonTooLong('$workshopReasonLimit');
  return l10n.workshopMineReasonBadChars;
}
