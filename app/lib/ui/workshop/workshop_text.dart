import '../../l10n/l10n.dart';
import '../../state/workshop_catalog_state.dart' show workshopCategoryLabelForL10n;
import '../../workshop/workshop_models.dart';

String? workshopErrorText(L10n l10n, String? code) => code == null ? null : workshopErrorLine(l10n, code);

String workshopErrorLine(L10n l10n, String code) => switch (code) {
  'workshop_network' || 'workshop_download_unavailable' => l10n.workshopErrorNetwork,
  'workshop_timeout' => l10n.workshopErrorTimeout,
  'workshop_http' ||
  'workshop_redirect' ||
  'workshop_storage_unavailable' ||
  'workshop_state_invalid' ||
  'workshop_state_conflict' ||
  'workshop_capacity' ||
  'workshop_moc_policy_unavailable' => l10n.workshopErrorServer,
  'workshop_rate_limited' => l10n.workshopErrorRateLimited,
  'workshop_bad_response' ||
  'workshop_bad_catalog' ||
  'workshop_catalog_rollback' ||
  'workshop_cache_invalid' ||
  'workshop_download_range' => l10n.workshopErrorBadData,
  'workshop_catalog_changed' => l10n.workshopErrorCatalogChanged,
  'workshop_not_found' => l10n.workshopErrorNotFound,
  'workshop_version_withdrawn' || 'workshop_version_rewritten' => l10n.workshopErrorWithdrawn,
  'workshop_min_app' || 'workshop_app_version_unknown' || 'workshop_app_too_old' => l10n.workshopErrorMinApp,
  'workshop_unsupported_kind' => l10n.workshopErrorUnsupported,
  'workshop_upload_disabled' => l10n.workshopErrorUploadOff,
  'workshop_no_space' => l10n.workshopErrorNoSpace,
  'workshop_storage' || 'workshop_cache_storage' || 'workshop_export_exists' => l10n.workshopErrorStorage,
  'workshop_size_mismatch' || 'workshop_sha_mismatch' => l10n.workshopErrorIntegrity,
  'workshop_downgrade' => l10n.workshopErrorDowngrade,
  'workshop_install_record' || 'workshop_install_conflict' => l10n.workshopErrorInstallRecord,
  'workshop_other_origin' => l10n.workshopErrorOtherOrigin,
  'workshop_account_auth_required' || 'workshop_account_auth_invalid' || 'workshop_profile_required' => l10n.workshopErrorSignIn,
  'workshop_consent_required' || 'workshop_confirmation_stale' => l10n.workshopErrorConsent,
  'workshop_account_origin' => l10n.workshopErrorAccountMismatch,
  'workshop_account_unavailable' => l10n.workshopErrorAccountDown,
  'workshop_preferences' => l10n.workshopErrorPreferences,
  'workshop_busy' => l10n.workshopErrorBusy,
  'workshop_cancelled' => l10n.workshopErrorCancelled,
  'workshop_unconfigured' || 'workshop_untrusted_origin' => l10n.workshopNotOpenMessage,
  _ when _packCode.hasMatch(code) => l10n.workshopErrorPackage(code.substring('workshop_'.length)),
  _ => l10n.workshopErrorWithCode(code.startsWith('workshop_') ? code.substring('workshop_'.length) : code),
};

final _packCode = RegExp(r'^workshop_(?:companion|pet|theme|png|sheet|pack|zip|archive|moc)_');

String workshopExceptionText(L10n l10n, WorkshopException error) =>
    error.resultUnknown ? l10n.workshopErrorUnknownResult : workshopErrorLine(l10n, error.code);

String workshopTitleOf(WorkshopMetadata metadata, String languageCode) {
  final own = metadata.title[languageCode]?.trim();
  if (own != null && own.isNotEmpty) return own;
  if (!languageCode.startsWith('zh')) {
    final en = metadata.title['en']?.trim();
    if (en != null && en.isNotEmpty) return en;
  }
  for (final other in metadata.title.values) {
    if (other.trim().isNotEmpty) return other.trim();
  }
  return metadata.id;
}

String workshopKindText(L10n l10n, String kind) => switch (kind) {
  'pet' => l10n.workshopKindPet,
  'theme' => l10n.workshopKindTheme,
  _ => kind,
};

String workshopCategoryText(L10n l10n, String category) => workshopCategoryLabelForL10n(l10n, category);

String workshopHostText(Uri origin) {
  final host = origin.host.contains(':') ? '[${origin.host}]' : origin.host;
  return origin.hasPort ? '$host:${origin.port}' : host;
}
