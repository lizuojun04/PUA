import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale, WidgetsBinding;

import 'platform.dart';
import 'window.dart';

import '../l10n/l10n.dart';
import 'native/app_channel.dart';
import 'native/feel_channel.dart';
import 'native/files_channel.dart';

typedef ChannelHandler = Future<Object?> Function(String method, Object? arguments);

Future<Object?> _handleNotifyChannel(String method, Object? arguments) async {
  if (method == 'updateChannels') {
    final locale = arguments is Map ? arguments['locale'] : null;
    final resolved = switch (locale) {
      String code when code.isNotEmpty => AppLocale.resolve(Locale(code), null),
      _ => AppLocale.resolve(null, WidgetsBinding.instance.platformDispatcher.locales),
    };
    await DesktopWindow.instance.refreshTrayMenu(locale: resolved);
    return null;
  }
  return DesktopChannels.notAvailable;
}

abstract final class DesktopChannels {
  static const notAvailable = _NotAvailable();

  static final Map<String, ChannelHandler> handlers = {
    'dsh/app': handleAppChannel,
    'dsh/feel': handleFeelChannel,
    'dsh/files': handleFilesChannel,
    'dsh/notify': _handleNotifyChannel,
  };

  static const silentEvents = {
    'dsh/companion_screen/state',
    'dsh/guest/events',
    'dsh/notify/actions',
    'dsh/notify/taps',
    'dsh/performance/events',
    'dsh/phone/events',
    'dsh/phone/preview',
    'dsh/phone_link/events',
    'dsh/native-media/events',
    'dsh/runtime/events',
    'dsh/voice/events',
  };
}

class _NotAvailable {
  const _NotAvailable();
}

BinaryMessenger withDesktopChannels(BinaryMessenger inner) => isDesktop ? DesktopMessenger(inner) : inner;

class DesktopMessenger implements BinaryMessenger {
  DesktopMessenger(this._inner);

  final BinaryMessenger _inner;

  static const _codec = StandardMethodCodec();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (message == null) return _inner.send(channel, message);
    final handler = DesktopChannels.handlers[channel];
    if (handler != null) return _answer(handler, message);
    if (DesktopChannels.silentEvents.contains(channel)) return Future.value(_codec.encodeSuccessEnvelope(null));
    return _inner.send(channel, message);
  }

  Future<ByteData?> _answer(ChannelHandler handler, ByteData message) async {
    final call = _codec.decodeMethodCall(message);
    try {
      final result = await handler(call.method, call.arguments);
      if (identical(result, DesktopChannels.notAvailable)) return null;
      return _codec.encodeSuccessEnvelope(result);
    } on PlatformException catch (e) {
      return _codec.encodeErrorEnvelope(code: e.code, message: e.message, details: e.details);
    }
  }

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _inner.handlePlatformMessage(channel, data, callback);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => _inner.setMessageHandler(channel, handler);
}
