import 'dart:convert';
import 'dart:io' show gzip, GZipCodec;
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Mac, SecretBox, SecretBoxAuthenticationError, SecretKeyData;
import 'package:cryptography/dart.dart' show DartAesGcm;

const hostedMagic = [0x44, 0x53, 0x47, 0x31];
const hostedIvLength = 12;
const hostedTagLength = 16;
const hostedKeyLength = 32;

const hostedMaxPlainBytes = 64 * 1024 * 1024;

class HostedFormatException implements Exception {
  const HostedFormatException(this.reason);
  final String reason;

  @override
  String toString() => 'HostedFormatException: $reason';
}

final _random = Random.secure();

Uint8List _randomBytes(int n) => Uint8List.fromList(List.generate(n, (_) => _random.nextInt(256)));

Uint8List newHostedKey() => _randomBytes(hostedKeyLength);

String encodeHostedKey(List<int> key) => base64Url.encode(key).replaceAll('=', '');

Uint8List? decodeHostedKey(String text) {
  if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(text)) return null;
  try {
    final bytes = base64Url.decode('$text=');
    return bytes.length == hostedKeyLength ? Uint8List.fromList(bytes) : null;
  } on FormatException {
    return null;
  }
}

final _aes = DartAesGcm.with256bits();

Uint8List sealHostedRaw(Uint8List plain, Uint8List key, Uint8List iv) {
  if (key.length != hostedKeyLength) throw ArgumentError('key must be 32 bytes');
  if (iv.length != hostedIvLength) throw ArgumentError('iv must be 12 bytes');
  final box = _aes.encryptSync(plain, secretKeyData: SecretKeyData(key), nonce: iv);
  final head = hostedMagic.length + hostedIvLength;
  return Uint8List(head + box.cipherText.length + hostedTagLength)
    ..setAll(0, hostedMagic)
    ..setAll(hostedMagic.length, iv)
    ..setAll(head, box.cipherText)
    ..setAll(head + box.cipherText.length, box.mac.bytes);
}

Uint8List openHostedRaw(Uint8List blob, Uint8List key) {
  const head = 4 + hostedIvLength;
  if (blob.length < head + hostedTagLength) throw const HostedFormatException('short');
  for (var i = 0; i < hostedMagic.length; i++) {
    if (blob[i] != hostedMagic[i]) throw const HostedFormatException('magic');
  }
  if (key.length != hostedKeyLength) throw const HostedFormatException('key');
  final box = SecretBox(
    Uint8List.sublistView(blob, head, blob.length - hostedTagLength),
    nonce: Uint8List.sublistView(blob, 4, head),
    mac: Mac(Uint8List.sublistView(blob, blob.length - hostedTagLength)),
  );
  try {
    return Uint8List.fromList(_aes.decryptSync(box, secretKeyData: SecretKeyData(key)));
  } on SecretBoxAuthenticationError {
    throw const HostedFormatException('key');
  }
}

Uint8List sealHosted(List<int> file, Uint8List key, {Uint8List? iv}) =>
    sealHostedRaw(Uint8List.fromList(gzip.encode(file)), key, iv ?? _randomBytes(hostedIvLength));

Uint8List openHosted(Uint8List blob, Uint8List key) {
  final packed = openHostedRaw(blob, key);
  final out = BytesBuilder(copy: false);
  final sink = ByteConversionSink.withCallback((chunk) => out.add(chunk));
  final inflate = GZipCodec().decoder.startChunkedConversion(_CappedSink(sink, hostedMaxPlainBytes));
  try {
    const step = 64 * 1024;
    for (var at = 0; at < packed.length; at += step) {
      inflate.add(Uint8List.sublistView(packed, at, min(at + step, packed.length)));
    }
    inflate.close();
  } on HostedFormatException {
    rethrow;
  } catch (_) {
    throw const HostedFormatException('gzip');
  }
  return out.takeBytes();
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this._inner, this._limit);
  final ByteConversionSink _inner;
  final int _limit;
  int _total = 0;

  @override
  void add(List<int> data) {
    _total += data.length;
    if (_total > _limit) throw const HostedFormatException('too large');
    _inner.add(data);
  }

  @override
  void close() => _inner.close();
}
