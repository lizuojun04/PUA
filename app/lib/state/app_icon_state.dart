import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';

enum AppIcon {
  mist,
  night,
  frost,
  ink;

  String get label => switch (this) {
    mist => appL10n.stateIconMist,
    night => appL10n.stateIconNight,
    frost => appL10n.stateIconFrost,
    ink => appL10n.stateIconInk,
  };

  static AppIcon? byId(Object? id) {
    for (final icon in values) {
      if (icon.name == id) return icon;
    }
    return null;
  }
}

class AppIconState {
  const AppIconState({required this.current, this.mask});

  final AppIcon current;

  final List<double>? mask;

  AppIconState copyWith({AppIcon? current}) => AppIconState(current: current ?? this.current, mask: mask);
}

class LauncherIconChannel {
  const LauncherIconChannel([this.channel = const MethodChannel('dsh/launcher_icon')]);

  final MethodChannel channel;

  Future<AppIconState?> state() async {
    try {
      final raw = await channel.invokeMapMethod<String, Object?>('state');
      final current = AppIcon.byId(raw?['current']);
      if (current == null) return null;
      final mask = raw?['mask'];
      return AppIconState(
        current: current,
        mask: mask is List && mask.length >= 6 && mask.every((v) => v is num)
            ? List.unmodifiable([for (final v in mask) (v as num).toDouble()])
            : null,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<AppIcon?> set(AppIcon icon) async {
    try {
      final raw = await channel.invokeMapMethod<String, Object?>('set', {'id': icon.name});
      return AppIcon.byId(raw?['current']);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

final launcherIconChannelProvider = Provider<LauncherIconChannel>((ref) => const LauncherIconChannel());

final appIconProvider = AsyncNotifierProvider<AppIconController, AppIconState>(AppIconController.new);

class AppIconController extends AsyncNotifier<AppIconState> {
  Future<void> _queue = Future.value();

  @override
  Future<AppIconState> build() async =>
      await ref.read(launcherIconChannelProvider).state() ?? const AppIconState(current: AppIcon.mist);

  Future<bool> select(AppIcon icon) {
    if (state.value case final shown?) state = AsyncData(shown.copyWith(current: icon));
    final channel = ref.read(launcherIconChannelProvider);
    final done = Completer<bool>();
    _queue = _queue.then((_) async {
      var now = await channel.set(icon);
      now ??= (await channel.state())?.current;
      if (ref.mounted && now != null) {
        if (state.value case final shown? when shown.current == icon) {
          state = AsyncData(shown.copyWith(current: now));
        }
      }
      done.complete(now == icon);
    });
    return done.future;
  }
}
