import 'package:flutter/services.dart';

import 'binary_text.dart';
import 'paste_reader.dart';

BinaryMessenger clipboardMessengerFor(String os, BinaryMessenger inner) => switch (os) {
  'ohos' => PasteButtonMessenger(inner),
  'android' => ClipboardTextMessenger(inner),
  _ => inner,
};

class ClipboardTextMessenger implements BinaryMessenger {
  ClipboardTextMessenger(this._inner);

  final BinaryMessenger _inner;

  static const _codec = JSONMethodCodec();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    final reply = _inner.send(channel, message);
    if (reply == null || channel != SystemChannels.platform.name || message == null) return reply;
    if (_codec.decodeMethodCall(message).method != 'Clipboard.getData') return reply;
    return reply.then((data) {
      if (data == null) return data;
      try {
        final value = _codec.decodeEnvelope(data);
        if (value is Map && value['text'] is String && looksLikeBytes(value['text'] as String)) {
          return _codec.encodeSuccessEnvelope(null);
        }
      } on PlatformException catch (_) {}
      return data;
    });
  }

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _inner.handlePlatformMessage(channel, data, callback);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => _inner.setMessageHandler(channel, handler);
}

class PasteButtonMessenger implements BinaryMessenger {
  PasteButtonMessenger(this._inner, {Future<PasteResult> Function()? read}) : _read = read ?? _readOnce;

  final BinaryMessenger _inner;
  final Future<PasteResult> Function() _read;

  static final _reader = PasteReader(ohos: true);
  static Future<PasteResult> _readOnce() => _reader.begin().finish();

  static const _codec = JSONMethodCodec();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (channel == SystemChannels.platform.name && message != null) {
      if (_codec.decodeMethodCall(message).method == 'Clipboard.getData') return _answer();
    }
    return _inner.send(channel, message);
  }

  Future<ByteData?> _answer() async {
    final text = (await _read()).text;
    return _codec.encodeSuccessEnvelope(text == null ? null : <String, Object?>{'text': text});
  }

  @override
  Future<void> handlePlatformMessage(String channel, ByteData? data, PlatformMessageResponseCallback? callback) =>
      // ignore: deprecated_member_use
      _inner.handlePlatformMessage(channel, data, callback);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) => _inner.setMessageHandler(channel, handler);
}
