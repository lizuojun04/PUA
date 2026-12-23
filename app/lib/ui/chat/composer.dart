// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../desktop/image_clipboard.dart';
import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../common/expand_reveal.dart';
import '../common/fluid_bits.dart';
import '../common/smooth_size.dart';
import '../fx/voice_glow/voice_beam.dart';
import '../pets/pet_perch.dart';
import '../settings/voice_settings_page.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'fullscreen_draft.dart';
import 'voice/voice_controller.dart';
import 'voice/voice_widgets.dart';
import 'widgets/quote_chip.dart' show ClosingTrayChild;

const _lineHeight = 1.45;

class Composer extends StatefulWidget {
  const Composer({
    super.key,
    this.footer,
    this.fullscreen = false,
    this.onFullscreenChanged,
    this.keyboardInset = 0,
    required this.controller,
    required this.connected,
    required this.running,
    required this.onSend,
    required this.onStop,
    this.focusNode,
    this.groupId = EditableText,
    this.busy = false,
    this.stopping = false,
    this.sessionReady = true,
    this.accessory,
    this.leading,
    this.tray,
    this.hasAttachments = false,
    this.onSendOptions,
    this.voice,
    this.onKeyEvent,
    this.placeholder,
    this.waiting = false,
    this.waitHint,
    this.runningHint,
    this.modeLabel,
    this.onContentInserted,
    this.maxLines = 6,
    this.hardwareEnterSends = false,
    this.sendWhenEmpty = false,
    this.emptySendLabel,
    this.sendSound = true,
  }) : assert(!fullscreen || onFullscreenChanged != null);

  final TextEditingController controller;
  final FocusNode? focusNode;

  final bool fullscreen;
  final ValueChanged<bool>? onFullscreenChanged;

  final Object groupId;

  final bool connected;

  final bool running;

  final bool busy;

  final bool stopping;

  final bool sessionReady;
  final VoidCallback onSend;
  final VoidCallback onStop;

  final Widget? accessory;

  final Widget? leading;

  final Widget? tray;

  final bool hasAttachments;

  final VoidCallback? onSendOptions;

  final VoiceInputController? voice;

  final FocusOnKeyEventCallback? onKeyEvent;

  final String? placeholder;

  final bool waiting;

  final String? waitHint;

  final String? runningHint;

  final String? modeLabel;

  final ValueChanged<KeyboardInsertedContent>? onContentInserted;

  final int maxLines;

  final bool hardwareEnterSends;

  final bool sendWhenEmpty;
  final String? emptySendLabel;

  final bool sendSound;

  final Widget? footer;

  final double keyboardInset;

  static int linesFor(BuildContext pageContext) {
    final available = MediaQuery.sizeOf(pageContext).height - MediaQuery.viewInsetsOf(pageContext).bottom;
    final line = MediaQuery.textScalerOf(pageContext).scale(_fontSize) * _lineHeight;
    if (line <= 0 || available <= 0) return 2;
    return (available * 0.4 / line).floor().clamp(2, 6);
  }

  static void prepareFooterAction(BuildContext context) =>
      context.findAncestorStateOfType<_ComposerState>()?._clearHiddenKeyboardFocus();

  @override
  State<Composer> createState() => _ComposerState();
}

const double _keySize = 36;
const double _keyGap = 6;

const double _rowsMinHeight = 150;

const double _fontSize = 15.0;

class _ComposerState extends State<Composer> with SingleTickerProviderStateMixin {
  Duration? _lastEscape;
  final _fieldKey = GlobalKey();
  late final _draftEmpty = ValueNotifier(widget.controller.text.trim().isEmpty);

  void _draftChanged() {
    _draftEmpty.value = widget.controller.text.trimLeft().isEmpty;
    if (!_typing) _syncOpen(fromDraft: true);
  }

  late final AnimationController _openController = AnimationController(vsync: this, duration: AppMotion.collapse);
  late final CurvedAnimation _open = CurvedAnimation(parent: _openController, curve: AppMotion.collapseCurve);
  late final CurvedAnimation _footerFade = CurvedAnimation(
    parent: _open,
    curve: const Interval(0.35, 1.0, curve: Curves.easeOut),
    reverseCurve: const Interval(0.0, 0.55, curve: Curves.easeIn),
  );
  String? _lastModeLabel;

  bool _keyboardDown = false;
  double _keyboardPeak = 0;

  double? _restWidth;

  bool _measureScheduled = false;

  bool _recheckAfterMeasure = false;

  bool get _typing => widget.footer != null && (widget.focusNode?.hasFocus ?? false) && !_keyboardDown;

  void _clearHiddenKeyboardFocus() {
    if (_keyboardDown && (widget.focusNode?.hasFocus ?? false)) {
      widget.focusNode!.unfocus();
    }
  }

  void _applyOpen(bool open) {
    _openController.duration = AppMotion.of(context, AppMotion.collapse);
    if (open && _openController.status != AnimationStatus.forward && !_openController.isCompleted) {
      unawaited(_openController.forward());
    } else if (!open && _openController.status != AnimationStatus.reverse && !_openController.isDismissed) {
      unawaited(_openController.reverse());
    }
  }

  bool _draftWrapsOnOneRow() {
    final rest = _restWidth;
    if (rest == null || rest <= 0 || widget.maxLines <= 1) return false;
    final box = _fieldKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached) return false;
    final line = MediaQuery.textScalerOf(context).scale(_fontSize) * _lineHeight;
    final textPad = math.max(4.0, (_keySize - line) / 2);
    final singleLine = line + 2 * textPad;
    final height = box.getDryLayout(BoxConstraints.tightFor(width: rest)).height;
    return height > singleLine + line * 0.5;
  }

  void _scheduleMeasure({bool fromDraft = false}) {
    if (_measureScheduled) {
      final phase = WidgetsBinding.instance.schedulerPhase;
      if (phase == SchedulerPhase.postFrameCallbacks || (fromDraft && phase == SchedulerPhase.persistentCallbacks)) {
        _recheckAfterMeasure = true;
      }
      return;
    }
    _measureScheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _measureScheduled = false;
        if (_recheckAfterMeasure) {
          _recheckAfterMeasure = false;
          _scheduleMeasure();
          return;
        }
        _syncOpen(canMeasure: true);
      })
      ..ensureVisualUpdate();
  }

  void _onRestWidthChanged(double width) {
    final prev = _restWidth;
    _restWidth = width;
    if (prev != null && (width - prev).abs() <= 0.5) return;
    if (!_typing && widget.controller.text.isNotEmpty) _scheduleMeasure();
  }

  void _syncOpen({bool canMeasure = false, bool fromDraft = false}) {
    if (!mounted || widget.fullscreen) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (_typing) {
      _applyOpen(true);
      return;
    }
    final text = widget.controller.text;
    if (text.isEmpty || MediaQuery.sizeOf(context).height - widget.keyboardInset < _rowsMinHeight) {
      _applyOpen(false);
      return;
    }
    if (widget.maxLines > 1 && text.contains('\n')) {
      _applyOpen(true);
      return;
    }
    if (!canMeasure) {
      _scheduleMeasure(fromDraft: fromDraft);
      return;
    }
    _applyOpen(_draftWrapsOnOneRow());
  }

  void _focusChanged() {
    if (widget.focusNode?.hasFocus ?? false) _keyboardDown = false;
    _syncOpen();
  }

  void _keyboardMoved(double before) {
    final inset = widget.keyboardInset;
    if (inset == before || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    if (inset > before) {
      _keyboardDown = false;
      if (inset > _keyboardPeak) _keyboardPeak = inset;
    } else if (inset < _keyboardPeak * 0.5) {
      _keyboardDown = true;
      _keyboardPeak = 0;
    }
    _syncOpen();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncOpen(canMeasure: true));
  }

  void _send() {
    if (!widget.connected || !widget.sessionReady || widget.busy) return;
    Feel.moment(Haptic.send, widget.sendSound ? Cue.send : null);
    widget.onSend();
  }

  void _stop() {
    if (!widget.connected || !widget.sessionReady || widget.busy || widget.stopping) return;
    Feel.moment(Haptic.stopped, Cue.stopped);
    widget.onStop();
  }

  KeyEventResult _hardwareKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final composing = widget.controller.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      _lastEscape = null;
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    if (widget.fullscreen) {
      if (key != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
      if (event is KeyDownEvent) widget.onFullscreenChanged!(false);
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.escape) _lastEscape = null;
    final sendEnter =
        keys.isControlPressed ||
        keys.isMetaPressed ||
        (widget.hardwareEnterSends && !keys.isShiftPressed && !keys.isAltPressed);
    if (sendEnter && (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter)) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      final draft = widget.controller.text.trim().isNotEmpty || widget.hasAttachments || widget.sendWhenEmpty;
      final dictating = widget.voice?.active ?? false;
      if (draft && widget.connected && !widget.busy && !dictating) _send();
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.ignored;
    if (key != LogicalKeyboardKey.escape || !widget.running) {
      _lastEscape = null;
      return KeyEventResult.ignored;
    }
    if (!widget.sessionReady || !widget.connected || widget.busy || widget.stopping) {
      _lastEscape = null;
      return KeyEventResult.handled;
    }
    final last = _lastEscape;
    _lastEscape = event.timeStamp;
    if (last != null && event.timeStamp - last <= const Duration(milliseconds: 500)) {
      _lastEscape = null;
      _stop();
    }
    return KeyEventResult.handled;
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_draftChanged);
    widget.voice?.onMessage = _voiceMessage;
    widget.focusNode?.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_draftChanged);
      widget.controller.addListener(_draftChanged);
      _draftChanged();
    }
    if (oldWidget.sessionReady != widget.sessionReady ||
        oldWidget.fullscreen != widget.fullscreen ||
        oldWidget.connected != widget.connected ||
        oldWidget.running != widget.running ||
        oldWidget.controller != widget.controller ||
        oldWidget.focusNode != widget.focusNode ||
        oldWidget.busy != widget.busy ||
        oldWidget.stopping != widget.stopping) {
      _lastEscape = null;
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode?.removeListener(_focusChanged);
      widget.focusNode?.addListener(_focusChanged);
    }
    if (oldWidget.keyboardInset != widget.keyboardInset) _keyboardMoved(oldWidget.keyboardInset);
    if (oldWidget.fullscreen != widget.fullscreen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.controller.selection.isValid) return;
        final editor = widget.focusNode?.context?.findAncestorStateOfType<EditableTextState>();
        editor?.bringIntoView(widget.controller.selection.extent);
      });
    }
    if ((oldWidget.footer == null) != (widget.footer == null) || (oldWidget.fullscreen && !widget.fullscreen)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncOpen(canMeasure: true));
    } else if (oldWidget.maxLines != widget.maxLines && !_typing) {
      _scheduleMeasure();
    }
    if (oldWidget.voice != widget.voice) {
      if (oldWidget.voice?.onMessage == _voiceMessage) {
        oldWidget.voice?.onMessage = null;
      }
      widget.voice?.onMessage = _voiceMessage;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_draftChanged);
    _draftEmpty.dispose();
    widget.focusNode?.removeListener(_focusChanged);
    _footerFade.dispose();
    _open.dispose();
    _openController.dispose();
    if (widget.voice?.onMessage == _voiceMessage) {
      widget.voice?.onMessage = null;
    }
    super.dispose();
  }

  void _voiceMessage(VoiceMessage message) {
    if (!mounted) return;
    final voice = widget.voice;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message.text),
          persist: false,
          action: message.openSettings && voice != null
              ? SnackBarAction(label: appL10n.chatGoToSettings, onPressed: () => voice.bridge.openSettings())
              : message.change
              ? SnackBarAction(
                  label: appL10n.nearbyChange,
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VoiceSettingsPage())),
                )
              : null,
        ),
      );
  }

  void _startVoice({bool hold = false}) {
    final voice = widget.voice;
    if (voice == null) return;
    (widget.focusNode ?? FocusManager.instance.primaryFocus)?.unfocus();
    unawaited(voice.start(hold: hold));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final textStyle = theme.textTheme.bodyLarge?.copyWith(fontSize: _fontSize, height: _lineHeight);
    final line = MediaQuery.textScalerOf(context).scale(_fontSize) * _lineHeight;
    final textPad = math.max(4.0, (_keySize - line) / 2);
    final voice = widget.voice;
    voice?.ensureFresh();
    final themeStyle = DshThemeStyle.of(context);
    final themeHint = themeStyle.localized(themeStyle.components.composerHint);

    return PetPerch(
      kind: PerchKind.composer,
      child: _ComposerGlass(
        open: _open,
        child: ListenableBuilder(
          listenable: Listenable.merge([_draftEmpty, ?voice]),
          builder: (context, _) {
            final fullscreen = widget.fullscreen;
            final phase = voice?.phase ?? VoicePhase.idle;
            final dictating = phase == VoicePhase.listening || phase == VoicePhase.transcribing;
            final empty = _draftEmpty.value && !widget.hasAttachments;
            final showStop = widget.running && empty && !dictating;
            final micAvailable = !dictating && !showStop && !widget.busy && (voice?.available ?? false);
            final showMic = micAvailable && empty;
            final enabled =
                !widget.busy && widget.connected && widget.sessionReady && (showStop || !empty || widget.sendWhenEmpty);
            final emptySend = empty && widget.sendWhenEmpty && !showStop && !showMic && !dictating;
            final waiting = widget.waiting || widget.waitHint != null;
            final hint = switch (phase) {
              VoicePhase.listening => l10n.chatListeningEllipsis,
              VoicePhase.transcribing => l10n.chatTranscribingEllipsis,
              _ =>
                !widget.connected
                    ? l10n.chatConnectToSend
                    : !widget.sessionReady
                    ? l10n.stateChatSynchronizing
                    : widget.waitHint ??
                          (widget.running && !waiting
                              ? widget.runningHint ?? l10n.chatGeneratingSteerHint
                              : widget.placeholder ?? themeHint ?? l10n.chatComposerHint),
            };
            final leading = dictating
                ? VoiceCancelKey(key: const ValueKey('voice-cancel'), onPressed: voice!.cancel)
                : widget.leading;
            final accessory = dictating
                ? VoiceWaveform(level: voice!.level, active: phase == VoicePhase.listening)
                : widget.accessory;

            final _KeyMode mode;
            if (dictating) {
              mode = _KeyMode.stopVoice;
            } else if (showStop) {
              mode = _KeyMode.stopRun;
            } else if (showMic) {
              mode = _KeyMode.mic;
            } else {
              mode = _KeyMode.send;
            }
            final keyBusy =
                widget.busy ||
                (showStop && widget.stopping) ||
                phase == VoicePhase.transcribing ||
                phase == VoicePhase.starting;
            final holdTarget = voice?.holding == true || (_draftEmpty.value && micAvailable && !keyBusy);

            final leadingKey = leading == null
                ? null
                : AnimatedSwitcher(
                    duration: AppMotion.of(context, AppMotion.quick),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(scale: anim, child: child),
                    ),
                    child: KeyedSubtree(key: ValueKey(dictating), child: leading),
                  );
            Widget field = Focus(
              key: _fieldKey,
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _hardwareKey,
              onFocusChange: (hasFocus) {
                if (!hasFocus) _lastEscape = null;
              },
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: fullscreen ? null : widget.onKeyEvent,
                child: VoicePressTarget(
                  onStart: holdTarget && !fullscreen ? () => _startVoice(hold: true) : null,
                  onEnd: (interrupted) => voice?.releaseHold(interrupted: interrupted),
                  child: TextField(
                    groupId: widget.groupId,
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    contentInsertionConfiguration: switch (widget.onContentInserted) {
                      final onInserted? => ContentInsertionConfiguration(
                        onContentInserted: onInserted,
                        allowedMimeTypes: const ['image/png', 'image/jpeg', 'image/gif', 'image/webp'],
                      ),
                      null => null,
                    },
                    readOnly: dictating || phase == VoicePhase.starting,
                    expands: fullscreen,
                    minLines: fullscreen ? null : 1,
                    maxLines: fullscreen ? null : widget.maxLines,
                    textAlignVertical: fullscreen ? TextAlignVertical.top : null,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    textCapitalization: TextCapitalization.sentences,
                    style: textStyle,
                    cursorColor: theme.colorScheme.primary,
                    decoration: InputDecoration(
                      hintText: fullscreen ? l10n.chatComposerHint : hint,
                      hintMaxLines: 1,
                      hintStyle: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: _fontSize,
                        color: dsh.textTertiary,
                        height: 1.45,
                      ),
                      filled: false,
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: textPad),
                    ),
                  ),
                ),
              ),
            );
            if (isDesktop && Platform.isLinux) {
              final insert = widget.onContentInserted;
              field = Actions(
                actions: {
                  if (insert != null && !dictating && phase != VoicePhase.starting)
                    PasteTextIntent: PasteImageAction(context, insert),
                },
                child: field,
              );
            }
            if (fullscreen) {
              return FullscreenDraft(
                groupId: widget.groupId,
                onDone: () => widget.onFullscreenChanged!(false),
                child: field,
              );
            }
            final sendKey = _SendButton(
              mode: mode,
              busy: keyBusy,
              quiet: (showStop && waiting && !widget.stopping) || emptySend,
              sendLabel: emptySend ? widget.emptySendLabel : null,
              enabled: switch (mode) {
                _KeyMode.mic => true,
                _KeyMode.stopVoice => phase == VoicePhase.listening,
                _ => enabled,
              },
              onLongPress: mode != _KeyMode.send || !enabled ? null : widget.onSendOptions,
              onTap: () {
                switch (mode) {
                  case _KeyMode.stopRun:
                    _stop();
                  case _KeyMode.send:
                    _send();
                  case _KeyMode.mic:
                    _startVoice();
                  case _KeyMode.stopVoice:
                    voice?.stop();
                }
              },
            );
            final footer = widget.footer;
            final accessorySlot = SmoothSize(
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.std,
              alignment: AlignmentDirectional.centerEnd,
              child: AnimatedSwitcher(
                duration: AppMotion.of(context, AppMotion.quick),
                switchInCurve: AppMotion.std,
                switchOutCurve: AppMotion.std,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: ScaleTransition(scale: Tween(begin: 0.9, end: 1.0).animate(anim), child: child),
                ),
                child: accessory == null
                    ? const SizedBox.shrink(key: ValueKey('none'))
                    : Padding(
                        key: ValueKey(dictating ? 'voice-wave' : 'accessory'),
                        padding: EdgeInsets.only(right: footer == null ? 2 : _keyGap),
                        child: accessory,
                      ),
              ),
            );
            final actions = <Widget>[
              accessorySlot,
              VoicePressTarget(
                onStart: voice?.holding == true || (mode == _KeyMode.mic && !keyBusy)
                    ? () => _startVoice(hold: true)
                    : null,
                onEnd: (interrupted) => voice?.releaseHold(interrupted: interrupted),
                child: sendKey,
              ),
            ];
            final row = _ComposerRows(
              open: _open,
              onRestWidthChanged: _onRestWidthChanged,
              text: SmoothSize(
                duration: AppMotion.of(context, AppMotion.quick),
                curve: AppMotion.std,
                alignment: Alignment.bottomCenter,
                child: field,
              ),
              leading: leadingKey ?? const SizedBox.shrink(),
              footer: dictating || footer == null
                  ? const SizedBox.shrink()
                  : FadeTransition(
                      opacity: _footerFade,
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (_) => _clearHiddenKeyboardFocus(),
                        child: footer,
                      ),
                    ),
              trailing: SizedBox(
                height: _keySize,
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            );
            if (widget.modeLabel case final label?) _lastModeLabel = label;
            final content = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExpandReveal(
                  open: widget.modeLabel != null,
                  child: _lastModeLabel == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(_keyGap, 2, _keyGap, _keyGap),
                          child: Text(
                            _lastModeLabel!,
                            style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ),
                ),
                ExpandReveal(
                  open: widget.tray != null,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(_keyGap, 2, _keyGap, _keyGap),
                    child: ClosingTrayChild(widget.tray),
                  ),
                ),
                row,
              ],
            );
            final padded = Padding(
              padding: EdgeInsets.fromLTRB(leading == null ? 18 : _keyGap, _keyGap, _keyGap, _keyGap),
              child: content,
            );
            final closedBeamRadius = themeStyle.pack == null ? AppShape.xl : themeStyle.composerRadius;
            final openedBeamRadius = themeStyle.pack == null ? AppShape.lg : themeStyle.scaleRadius(AppShape.lg);
            Widget buildVoiceBeam(double radius) => VoiceBeam(
              active: dictating,
              level: voice!.level,
              levelScale: voice.engine == VoiceEngine.system ? VoiceLevelScale.linear : VoiceLevelScale.playback,
              borderRadius: radius,
              child: const SizedBox.expand(),
            );
            return PetCover(
              active: dictating,
              child: voice == null
                  ? padded
                  : Stack(
                      children: [
                        Positioned.fill(
                          child: IgnorePointer(
                            child: AnimatedBuilder(
                              animation: _open,
                              builder: (_, _) =>
                                  buildVoiceBeam(ui.lerpDouble(closedBeamRadius, openedBeamRadius, _open.value)!),
                            ),
                          ),
                        ),
                        padded,
                      ],
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _ComposerGlass extends StatelessWidget {
  const _ComposerGlass({required this.open, required this.child});

  final Animation<double> open;
  final Widget child;

  static const _opened = BorderRadius.all(Radius.circular(AppShape.lg));

  @override
  Widget build(BuildContext context) {
    final open = this.open;
    final themeStyle = DshThemeStyle.of(context);
    final closedRadius = themeStyle.pack == null
        ? AppShape.radiusXl
        : BorderRadius.all(Radius.circular(themeStyle.composerRadius));
    final openedRadius = themeStyle.pack == null ? _opened : themeStyle.scaledBorderRadius(AppShape.lg);
    final scheme = Theme.of(context).colorScheme;
    final GlassStyle? variantStyle = switch (themeStyle.components.composerStyle) {
      ThemeComposerStyle.floatingGlass => null,
      ThemeComposerStyle.solidPaper => GlassStyle(
        fill: scheme.surfaceContainerLowest,
        fallbackFill: scheme.surfaceContainerLowest,
        hairline: scheme.outlineVariant,
        hairlineWidth: themeStyle.borderWidth.clamp(0.5, 2.5),
        rim: Colors.transparent,
      ),
      ThemeComposerStyle.outlined => GlassStyle(
        fill: scheme.surface.withValues(alpha: 0.92),
        fallbackFill: scheme.surface,
        hairline: scheme.outline,
        hairlineWidth: themeStyle.borderWidth.clamp(1.0, 2.5),
        rim: Colors.transparent,
      ),
    };
    final fill = themeStyle.composerFill;
    final border = themeStyle.composerBorder;
    final overrideStyle = fill == null && border == null
        ? variantStyle
        : (variantStyle ?? DshSurfaces.of(context).chrome).copyWith(
            fill: fill,
            fallbackFill: fill == null ? null : Color.alphaBlend(fill, scheme.surface),
            hairline: border,
          );
    return AnimatedBuilder(
      animation: open,
      builder: (context, child) => GlassSurface(
        tier: GlassTier.chrome,
        style: overrideStyle,
        borderRadius: BorderRadius.lerp(closedRadius, openedRadius, open.value),
        child: child,
      ),
      child: child,
    );
  }
}

class _ComposerRows extends MultiChildRenderObjectWidget {
  _ComposerRows({
    required this.open,
    this.onRestWidthChanged,
    required Widget text,
    required Widget leading,
    required Widget footer,
    required Widget trailing,
  }) : super(children: [text, leading, footer, trailing]);

  final Animation<double> open;
  final ValueChanged<double>? onRestWidthChanged;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderComposerRows(open, onRestWidthChanged);

  @override
  void updateRenderObject(BuildContext context, _RenderComposerRows renderObject) {
    renderObject
      ..open = open
      ..onRestWidthChanged = onRestWidthChanged;
  }
}

class _ComposerRowsParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderComposerRows extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ComposerRowsParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ComposerRowsParentData> {
  _RenderComposerRows(this._open, this.onRestWidthChanged);

  ValueChanged<double>? onRestWidthChanged;

  static const _gap = 8.0;

  static const _rowGap = _keyGap;

  static const _inset = 8.0;

  static const _rows = 2.0;

  Animation<double> _open;
  set open(Animation<double> value) {
    if (identical(value, _open)) return;
    if (attached) _open.removeListener(markNeedsLayout);
    _open = value;
    if (attached) _open.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _open.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _open.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ComposerRowsParentData) child.parentData = _ComposerRowsParentData();
  }

  bool get _footerLive => _open.value > 0.5;

  double _restWidth(double width, double leading, double trailing) =>
      math.max(0.0, width - (leading > 0 ? leading + _gap : 0) - _gap - trailing);

  double _textWidth(double width, double leading, double trailing) {
    final rest = _restWidth(width, leading, trailing);
    return math.max(0.0, ui.lerpDouble(rest, width - 2 * _inset, _open.value)!);
  }

  Size _measure(BoxConstraints constraints, ChildLayouter layoutChild) {
    final [text, leading, footer, trailing] = getChildrenAsList();
    final width = constraints.maxWidth;
    final loose = BoxConstraints(maxWidth: width);
    final lead = layoutChild(leading, loose);
    final trail = layoutChild(trailing, loose);
    final foot = layoutChild(
      footer,
      BoxConstraints(maxWidth: math.max(0.0, width - lead.width - trail.width - 2 * _rowGap)),
    );
    final field = layoutChild(text, BoxConstraints.tightFor(width: _textWidth(width, lead.width, trail.width)));
    final keys = math.max(math.max(lead.height, trail.height), foot.height);
    final height = ui.lerpDouble(math.max(field.height, keys), field.height + _rows + keys, _open.value)!;
    return constraints.constrain(Size(width, height));
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _measure(constraints, ChildLayoutHelper.dryLayoutChild);

  @override
  void performLayout() {
    size = _measure(constraints, ChildLayoutHelper.layoutChild);
    final [text, leading, footer, trailing] = getChildrenAsList();
    onRestWidthChanged?.call(_restWidth(size.width, leading.size.width, trailing.size.width));
    final t = _open.value;
    void place(RenderBox child, double x, double y) =>
        (child.parentData! as _ComposerRowsParentData).offset = Offset(x, y);
    final restX = leading.size.width > 0 ? leading.size.width + _gap : 0.0;
    final keys = math.max(math.max(leading.size.height, trailing.size.height), footer.size.height);
    final restTop = math.max(0.0, math.max(text.size.height, keys) - text.size.height);
    place(text, ui.lerpDouble(restX, _inset, t)!, ui.lerpDouble(restTop, 0, t)!);
    double centred(RenderBox child) => size.height - keys + (keys - child.size.height) / 2;
    place(leading, 0, centred(leading));
    place(footer, leading.size.width + _rowGap, centred(footer));
    place(trailing, size.width - trailing.size.width, centred(trailing));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in getChildrenAsList()) {
      if (child == childAfter(childAfter(firstChild!)!) && _open.value == 0) continue;
      context.paintChild(child, (child.parentData! as _ComposerRowsParentData).offset + offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final footer = childAfter(childAfter(firstChild!)!);
    for (final child in getChildrenAsList().reversed) {
      if (child == footer && !_footerLive) continue;
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as _ComposerRowsParentData).offset,
        position: position,
        hitTest: (result, transformed) => child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    final footer = childAfter(childAfter(firstChild!)!);
    for (final child in getChildrenAsList()) {
      if (child != footer || _footerLive) visitor(child);
    }
  }
}

enum _KeyMode {
  send,

  stopRun,

  mic,

  stopVoice,
}

class _SendButton extends StatefulWidget {
  const _SendButton({
    required this.mode,
    required this.busy,
    required this.enabled,
    required this.onTap,
    this.onLongPress,
    this.quiet = false,
    this.sendLabel,
  });

  final _KeyMode mode;

  final String? sendLabel;

  final bool quiet;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_SendButton> createState() => _SendButtonState();
}

class _SendButtonState extends State<_SendButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final fluid = AppMotion.fluid(context);
    final enabled = widget.enabled && !widget.busy;
    final mode = widget.mode;
    final themeStyle = DshThemeStyle.of(context);
    final sendStyle = themeStyle.components.sendButtonStyle;
    final inkMic = mode == _KeyMode.mic && sendStyle == ThemeSendButtonStyle.ink;
    final tonalKey = sendStyle == ThemeSendButtonStyle.tonal;
    final outlinedKey = sendStyle == ThemeSendButtonStyle.outlined;
    final mic = mode == _KeyMode.mic || widget.quiet;
    final active = enabled || widget.busy;
    final bg = inkMic
        ? colors.onSurface
        : mic
        ? colors.onSurface.withValues(alpha: 0.06)
        : active
        ? (themeStyle.sendButton ??
              (outlinedKey
                  ? Colors.transparent
                  : tonalKey
                  ? colors.primaryContainer
                  : colors.primary))
        : colors.onSurface.withValues(alpha: 0.12);
    final fg = inkMic
        ? colors.surface
        : mic
        ? colors.onSurface
        : active
        ? (themeStyle.onSendButton ??
              (outlinedKey
                  ? colors.primary
                  : tonalKey
                  ? colors.onPrimaryContainer
                  : colors.onPrimary))
        : colors.onSurface.withValues(alpha: 0.38);
    final outline = outlinedKey && !inkMic && !mic && active
        ? BorderSide(color: colors.primary, width: 1.5)
        : BorderSide.none;
    final keyShape = themeStyle.keyShape;
    final (icon, size, label) = switch (mode) {
      _KeyMode.send => (AppIcons.send, 20.0, widget.sendLabel ?? l10n.commonSend),
      _KeyMode.stopRun => (AppIcons.stopGenerating, 18.0, l10n.chatStopGenerating),
      _KeyMode.mic => (AppIcons.voice, 20.0, l10n.chatVoiceInput),
      _KeyMode.stopVoice => (AppIcons.stopGenerating, 18.0, l10n.chatStopVoiceInput),
    };
    final button = Semantics(
      button: true,
      enabled: enabled,
      label: widget.busy && mode == _KeyMode.stopRun ? l10n.commonStopping : label,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: enabled ? widget.onTap : null,
          onLongPress: widget.onLongPress == null
              ? null
              : () {
                  setState(() => _pressed = false);
                  Feel.press();
                  widget.onLongPress!();
                },
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: () => setState(() => _pressed = false),
          child: AnimatedScale(
            scale: _pressed ? 0.9 : 1,
            duration: fluid && !_pressed ? AppMotion.thumbCurve.duration : AppMotion.of(context, AppMotion.press),
            curve: fluid && !_pressed ? AppMotion.thumbCurve : AppMotion.std,
            child: AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.quick),
              width: _keySize,
              height: _keySize,
              decoration: keyShape != null
                  ? ShapeDecoration(
                      color: bg,
                      shape: keyShape.copyWith(side: outline),
                    )
                  : outlinedKey
                  ? BoxDecoration(color: bg, shape: BoxShape.circle, border: Border.fromBorderSide(outline))
                  : BoxDecoration(color: bg, shape: BoxShape.circle),
              child: AnimatedSwitcher(
                duration: fluid ? AppMotion.standard : AppMotion.of(context, AppMotion.quick),
                switchInCurve: fluid ? Curves.linear : AppMotion.enter,
                switchOutCurve: Curves.linear,
                transitionBuilder: (child, anim) =>
                    fluid ? _FluidKeySwap(animation: anim, child: child) : ScaleTransition(scale: anim, child: child),
                child: widget.busy
                    ? fluid
                          ? Center(
                              key: const ValueKey('busy'),
                              child: QuietArc(size: 16, color: fg),
                            )
                          : Padding(
                              key: const ValueKey('busy'),
                              padding: const EdgeInsets.all(11),
                              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                            )
                    : Icon(icon, key: ValueKey(mode), size: size, color: fg),
              ),
            ),
          ),
        ),
      ),
    );
    if (!isDesktop) return button;
    return Tooltip(
      message: widget.busy && mode == _KeyMode.stopRun ? l10n.commonStopping : label,
      waitDuration: const Duration(milliseconds: 500),
      child: button,
    );
  }
}

class _FluidKeySwap extends StatelessWidget {
  const _FluidKeySwap({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  static const _flight = 16.0;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) {
      final v = animation.value.clamp(0.0, 1.0);
      final leaving = animation.status == AnimationStatus.reverse;
      final flies = leaving && this.child.key == const ValueKey(_KeyMode.send);
      final away = flies ? _flight * Curves.easeIn.transform(1 - v) : 0.0;
      final scale = flies
          ? 1.0
          : leaving
          ? 0.4 + 0.6 * v
          : 0.4 + 0.6 * AppMotion.thumbCurve.transform(v);
      return Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(away, -away),
          child: Transform.scale(scale: scale, child: child),
        ),
      );
    },
  );
}
