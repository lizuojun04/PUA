import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../speech/voice_output.dart';
import '../../speech/voice_output_source.dart';
import '../../l10n/l10n.dart';
import '../../speech/deepseek_speech.dart';
import '../../speech/speech_settings.dart';
import '../../state/account_state.dart';
import '../providers/provider_widgets.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/semantic_colors.dart';

class SpeechOutputPage extends ConsumerStatefulWidget {
  const SpeechOutputPage({super.key});

  @override
  ConsumerState<SpeechOutputPage> createState() => _SpeechOutputPageState();
}

class _SpeechOutputPageState extends ConsumerState<SpeechOutputPage> {
  final _base = TextEditingController();
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _voice = TextEditingController();
  final _url = TextEditingController();
  final _headers = TextEditingController();
  final _body = TextEditingController();
  final _field = TextEditingController();
  final _presetKey = TextEditingController();
  final _presetVoice = TextEditingController();
  final _presetStyle = TextEditingController();
  bool _filled = false;

  late final VoiceOutputSettingsController _store = ref.read(speechVoiceSettingsProvider.notifier);

  SpeechOutputSpeaker get _speaker => ref.read(speechSpeakerProvider);

  SpeechOutputSettings? _seen;

  @override
  void initState() {
    super.initState();
    _store;
  }

  bool _obscure = true;
  Timer? _saveTimer;

  String? _preview;

  List<TextEditingController> get _all => [
    _base,
    _key,
    _model,
    _voice,
    _url,
    _headers,
    _body,
    _field,
    _presetKey,
    _presetVoice,
    _presetStyle,
  ];

  @override
  void dispose() {
    _saveTimer?.cancel();
    final pending = _pending();
    if (pending != null) scheduleMicrotask(() => unawaited(_store.update(pending)));
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  void _fill(SpeechOutputSettings s) {
    if (_filled) return;
    _filled = true;
    _base.text = s.openaiBase;
    _key.text = s.openaiKey;
    _model.text = s.openaiModel;
    _voice.text = s.openaiVoice;
    _url.text = s.customUrl;
    _headers.text = s.customHeaders;
    _body.text = s.customBody;
    _field.text = s.customField;
    _presetKey.text = s.presetKey;
    _presetVoice.text = s.presetVoice;
    _presetStyle.text = s.presetStyle;
  }

  SpeechOutputSettings _fromFields(SpeechOutputSettings s) => s.copyWith(
    presetKeys: {...s.presetKeys, s.preset: _presetKey.text.trim()},
    presetVoices: {...s.presetVoices, s.preset: _presetVoice.text.trim()}..removeWhere((_, voice) => voice.isEmpty),
    presetStyle: _presetStyle.text.trim(),
    openaiBase: _base.text.trim(),
    openaiKey: _key.text.trim(),
    openaiModel: _model.text.trim(),
    openaiVoice: _voice.text.trim(),
    customUrl: _url.text.trim(),
    customHeaders: _headers.text,
    customBody: _body.text,
    customField: _field.text.trim(),
  );

  void _edited() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _flush);
    if (_preview != null && _preview != '') setState(() => _preview = null);
  }

  SpeechOutputSettings? _pending() {
    final s = _seen;
    if (s == null || !_filled) return null;
    final next = _fromFields(s);
    final changed =
        next.plain().toString() != s.plain().toString() ||
        next.openaiKey != s.openaiKey ||
        next.customHeaders != s.customHeaders ||
        next.presetKeys.toString() != s.presetKeys.toString();
    return changed ? next : null;
  }

  void _flush() {
    _saveTimer?.cancel();
    final next = _pending();
    if (next == null) return;
    _seen = next;
    unawaited(_store.update(next));
  }

  Future<void> _choosePreset(SpeechOutputSettings s, String id) async {
    final merged = _fromFields(s);
    final next = merged.copyWith(preset: id);
    _seen = next;
    _presetKey.text = next.presetKey;
    _presetVoice.text = next.presetVoice;
    setState(() => _preview = null);
    await _store.update(next);
  }

  Future<void> _set(SpeechOutputSettings next) async {
    final merged = _fromFields(next);
    _seen = merged;
    await _store.update(merged);
  }

  Future<void> _try(SpeechOutputSettings s) async {
    _flush();
    setState(() => _preview = '');
    final hello = context.l10n.speechVoiceHello;
    final why = await _speaker.preview(_fromFields(s), hello);
    if (mounted) setState(() => _preview = why ?? 'ok');
  }

  String _why(String reason) {
    final l10n = context.l10n;
    return switch (reason) {
      'no-phone-voice' => l10n.speechOutputUnavailable,
      'not-set-up' => l10n.speechOutputNotSetUp,
      'no-deepseek' => ref.read(accountProvider).signedIn ? l10n.speechAccountUnusable : l10n.speechNoCredential,
      _ when reason.startsWith('deepseek ') => switch (reason.split(' ')[1]) {
        'noCredential' => l10n.speechNoCredential,
        'accountUnusable' => l10n.speechAccountUnusable,
        'signIn' => l10n.speechSignIn,
        'unauthorized' => l10n.speechUnauthorized,
        'insufficientBalance' => l10n.speechBalance,
        'rateLimited' => l10n.speechRateLimited,
        'busy' => l10n.speechBusy,
        'network' => l10n.speechNetwork,
        _ => l10n.speechOutputPreviewFailed(reason),
      },
      _ => l10n.speechOutputPreviewFailed(reason),
    };
  }

  Widget _text(
    TextEditingController controller, {
    String? hint,
    bool url = false,
    bool secret = false,
    int lines = 1,
  }) => TextField(
    controller: controller,
    onChanged: (_) => _edited(),
    onEditingComplete: _flush,
    minLines: lines,
    maxLines: secret ? 1 : (lines == 1 ? 1 : lines + 3),
    obscureText: secret && _obscure,
    obscuringCharacter: '•',
    autocorrect: false,
    enableSuggestions: !secret,
    enableIMEPersonalizedLearning: !secret,
    keyboardType: secret
        ? TextInputType.visiblePassword
        : url
        ? TextInputType.url
        : (lines > 1 ? TextInputType.multiline : TextInputType.text),
    style: lines > 1 ? const TextStyle(fontFamily: 'monospace', fontSize: 13) : null,
    decoration: InputDecoration(
      hintText: hint,
      suffixIcon: secret
          ? IconButton(
              tooltip: _obscure ? context.l10n.engineFieldShow : context.l10n.commonHide,
              icon: Icon(_obscure ? AppIcons.showSecret : AppIcons.hideSecret, size: 20),
              onPressed: () => setState(() => _obscure = !_obscure),
            )
          : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final title = l10n.speechVoiceTitle;
    final s = _seen = ref.watch(speechVoiceSettingsProvider);
    if (s == null) return AppPage.list(title: title, children: const []);
    final chosen = s.source;
    _fill(s);
    final busy = _preview == '';
    final status = switch (_preview) {
      null => null,
      '' => Text(l10n.speechOutputPreviewing, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
      'ok' => Text(l10n.speechOutputPreviewOk, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
      final reason => Text(_why(reason), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
    };

    return AppPage.list(
      title: title,
      children: [
        SettingsSection(
          title: l10n.speechOutputSource,
          children: [
            for (final (source, title, hint) in [
              (SpeechOutputSource.deepseek, l10n.speechVoiceDeepseek, l10n.speechVoiceDeepseekHint),
              (SpeechOutputSource.system, l10n.speechOutputSystem, l10n.speechOutputSystemHint),
              ...[
                (SpeechOutputSource.preset, l10n.speechOutputPreset, l10n.speechOutputPresetHint),
                (SpeechOutputSource.openai, l10n.speechOutputOpenai, l10n.speechOutputOpenaiHint),
                (SpeechOutputSource.custom, l10n.speechOutputCustom, l10n.speechOutputCustomHint),
              ],
            ])
              SettingsTile(
                title: title,
                subtitle: hint,
                chevron: false,
                key: ValueKey('voice-source-${source.name}'),
                trailing: chosen == source ? const Icon(AppIcons.selected, size: 20) : null,
                onTap: () {
                  setState(() => _preview = null);
                  unawaited(_set(s.copyWith(source: source, follow: false)));
                },
              ),
          ],
        ),
        if (chosen == SpeechOutputSource.deepseek)
          SettingsSection(
            title: l10n.speechOutputVoice,
            footer: Text(l10n.speechVoiceDeepseekFooter),
            children: [
              for (final voice in deepSeekVoices)
                SettingsTile(
                  key: ValueKey('voice-deepseek-$voice'),
                  title: switch (voice) {
                    'tide' => l10n.speechVoiceTide,
                    _ => l10n.speechVoiceStella,
                  },
                  chevron: false,
                  trailing: s.deepseekVoice == voice ? const Icon(AppIcons.selected, size: 20) : null,
                  onTap: () {
                    setState(() => _preview = null);
                    unawaited(_set(s.copyWith(deepseekVoice: voice)));
                  },
                ),
            ],
          ),
        if (chosen == SpeechOutputSource.preset) ...[
          SettingsSection(
            title: l10n.speechOutputService,
            children: [
              for (final preset in speechOutputPresets)
                SettingsTile(
                  title: preset.name,
                  subtitle: preset.site,
                  chevron: false,
                  trailing: s.preset == preset.id ? const Icon(AppIcons.selected, size: 20) : null,
                  onTap: () => unawaited(_choosePreset(s, preset.id)),
                ),
            ],
          ),
          SettingsSection(
            footer: Text(l10n.speechOutputPrivacy),
            children: [
              FormFieldGroup(
                children: [
                  FormFieldBlock(
                    label: 'API Key',
                    helper: l10n.speechOutputKeyWhere(s.presetInfo.site),
                    child: _text(_presetKey, hint: 'sk-…', secret: true),
                  ),
                  FormFieldBlock(
                    label: s.presetInfo.clones ? l10n.speechOutputPresetVoice : l10n.speechOutputVoice,
                    helper: l10n.speechOutputVoiceCustomHelper,
                    below: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final voice in s.presetInfo.voices)
                          ChoiceChip(
                            label: Text(switch (voice.kind) {
                              'f' => '${voice.id} · ${l10n.speechOutputFemale}',
                              'm' => '${voice.id} · ${l10n.speechOutputMale}',
                              _ => voice.id,
                            }),
                            selected: _presetVoice.text.trim() == voice.id,
                            onSelected: (_) {
                              setState(() => _presetVoice.text = voice.id);
                              _edited();
                            },
                          ),
                      ],
                    ),
                    child: _text(_presetVoice, hint: s.presetInfo.voices.first.id),
                  ),
                  if (s.presetInfo.styled)
                    FormFieldBlock(
                      label: l10n.speechOutputStyle,
                      helper: l10n.speechOutputStyleHelper,
                      child: _text(_presetStyle, hint: speechOutputStyleDefault, lines: 2),
                    ),
                ],
              ),
            ],
          ),
        ],
        if (chosen == SpeechOutputSource.openai)
          SettingsSection(
            title: l10n.speechOutputApi,
            footer: Text(l10n.speechOutputPrivacy),
            children: [
              FormFieldGroup(
                children: [
                  FormFieldBlock(
                    label: l10n.speechOutputBase,
                    helper: l10n.speechOutputBaseHelper,
                    child: _text(_base, hint: 'https://api.openai.com/v1', url: true),
                  ),
                  FormFieldBlock(
                    label: 'API Key',
                    helper: l10n.speechOutputKeyHelper,
                    child: _text(_key, hint: 'sk-…', secret: true),
                  ),
                  FormFieldBlock(
                    label: l10n.speechOutputModel,
                    child: _text(_model, hint: 'gpt-4o-mini-tts'),
                  ),
                  FormFieldBlock(
                    label: l10n.speechOutputVoice,
                    helper: l10n.speechOutputVoiceHelper,
                    child: _text(_voice, hint: 'alloy'),
                  ),
                ],
              ),
            ],
          ),
        if (chosen == SpeechOutputSource.custom)
          SettingsSection(
            title: l10n.speechOutputRequest,
            footer: Text(l10n.speechOutputPrivacy),
            children: [
              FormFieldGroup(
                children: [
                  FormFieldBlock(
                    label: l10n.speechOutputUrl,
                    helper: l10n.speechOutputUrlHelper,
                    child: _text(_url, hint: 'https://tts.example.com/speak', url: true),
                  ),
                  FormFieldBlock(
                    label: l10n.speechOutputMethod,
                    child: SegmentedPill<bool>(
                      segments: const [PillSegment(true, 'POST'), PillSegment(false, 'GET')],
                      selected: s.customPost,
                      onChanged: (post) => unawaited(_set(s.copyWith(customPost: post))),
                    ),
                  ),
                  FormFieldBlock(
                    label: l10n.speechOutputHeaders,
                    helper: l10n.speechOutputHeadersHelper,
                    child: _text(_headers, hint: 'Authorization: Bearer sk-…', lines: 2),
                  ),
                  if (s.customPost)
                    FormFieldBlock(
                      label: l10n.speechOutputBody,
                      helper: l10n.speechOutputBodyHelper,
                      child: _text(_body, hint: '{"text": "{text}"}', lines: 3),
                    ),
                  FormFieldBlock(
                    label: l10n.speechOutputField,
                    helper: l10n.speechOutputFieldHelper,
                    child: _text(_field, hint: 'data.audio'),
                  ),
                ],
              ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset + 8, 4, SettingsMetrics.inset + 8, 24),
          child: Row(
            children: [
              FilledButton.tonal(
                onPressed: busy ? null : () => unawaited(_try(s)),
                child: Text(l10n.speechOutputPreview),
              ),
              const SizedBox(width: 12),
              if (status != null) Expanded(child: status),
            ],
          ),
        ),
      ],
    );
  }
}
