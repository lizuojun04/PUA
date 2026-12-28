import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';

import '../../../state/model_channels_state.dart';
import '../../../state/providers_state.dart' show normalizeProviderKey;
import '../../common/masked_text_controller.dart';

class EndpointDraft {
  EndpointDraft(this.protocol, String url) : url = TextEditingController(text: url);

  String protocol;
  final TextEditingController url;
  final key = UniqueKey();
}

class PairDraft {
  PairDraft([String name = '', String value = ''])
    : name = TextEditingController(text: name),
      value = TextEditingController(text: value);

  final TextEditingController name;
  final TextEditingController value;
  final key = UniqueKey();

  void dispose() {
    name.dispose();
    value.dispose();
  }
}

class ChannelDraft extends ChangeNotifier {
  ChannelDraft(ModelChannel? channel) {
    if (channel == null) {
      fill(channelPresets.first);
    } else {
      preset = presetOf(channel);
      modelProvider = channel.modelProvider;
      _savedEndpoints = channel.endpoints;
      _savedProvider = channel.modelProvider;
      name.text = channel.name;
      note.text = channel.note;
      endpoints.addAll([for (final entry in channel.endpoints.entries) _endpoint(entry.key, entry.value)]);
      models = [...channel.models];
      for (final slot in channelModelSlots) {
        slots[slot]!.text = channel.modelSlots[slot] ?? '';
      }
      _otherSlots = {
        for (final entry in channel.modelSlots.entries)
          if (!channelModelSlots.contains(entry.key)) entry.key: entry.value,
      };
      authHeader = channel.authHeader;
      transport = channel.transport;
      channelEfforts.addAll(channel.channelEfforts);
      fallbackIds.addAll(channel.fallbackIds);
      headers.addAll([for (final entry in channel.headers.entries) _pair(entry.key, entry.value)]);
      extraEnv.addAll([for (final entry in channel.extraEnv.entries) _pair(entry.key, entry.value)]);
    }
    for (final field in _fields) {
      field.addListener(notifyListeners);
    }
  }

  ChannelPreset? preset;

  String? modelProvider;
  Map<String, String>? _savedEndpoints;
  String? _savedProvider;
  var _otherSlots = const <String, String>{};
  final name = TextEditingController();
  final note = TextEditingController();
  final key = MaskedTextController();
  final endpoints = <EndpointDraft>[];
  var models = <String>[];
  final slots = {for (final slot in channelModelSlots) slot: TextEditingController()};
  var authHeader = 'auto';
  var transport = 'gateway';
  final channelEfforts = <String, List<String>>{};
  final fallbackIds = <String>{};
  final headers = <PairDraft>[];
  final extraEnv = <PairDraft>[];

  List<Listenable> get _fields => [name, note, key, ...slots.values];

  void fill(ChannelPreset? preset) {
    final named = name.text.trim();
    if (named.isEmpty || named == this.preset?.name) name.text = preset?.name ?? '';
    this.preset = preset;
    modelProvider = preset?.modelProvider;
    _dropEndpoints();
    endpoints.addAll([
      if (preset == null)
        _endpoint('anthropic', '')
      else
        for (final entry in preset.endpoints.entries) _endpoint(entry.key, entry.value),
    ]);
    models = [...?preset?.models];
    notifyListeners();
  }

  EndpointDraft _endpoint(String protocol, String url) => EndpointDraft(protocol, url)..url.addListener(_addressEdited);

  void _addressEdited() {
    _rematch();
    notifyListeners();
  }

  void _rematch() {
    final map = endpointMap;
    final match = presetOfEndpoints(map);
    if (_savedEndpoints case final saved? when mapEquals(map, saved)) {
      preset = match;
      modelProvider = _savedProvider;
    } else if (match != preset) {
      preset = match;
      modelProvider = match?.modelProvider;
    }
  }

  PairDraft _pair([String name = '', String value = '']) => PairDraft(name, value)
    ..name.addListener(notifyListeners)
    ..value.addListener(notifyListeners);

  void addEndpoint(String protocol) {
    endpoints.add(_endpoint(protocol, ''));
    _rematch();
    notifyListeners();
  }

  void removeEndpoint(EndpointDraft endpoint) {
    endpoints.remove(endpoint);
    endpoint.url.dispose();
    _rematch();
    notifyListeners();
  }

  void addPair(List<PairDraft> pairs) {
    pairs.add(_pair());
    notifyListeners();
  }

  void removePair(List<PairDraft> pairs, PairDraft pair) {
    pairs.remove(pair);
    pair.dispose();
    notifyListeners();
  }

  void edit(VoidCallback change) {
    change();
    _rematch();
    notifyListeners();
  }

  List<String> get freeProtocols => [
    for (final protocol in channelProtocols)
      if (!endpoints.any((endpoint) => endpoint.protocol == protocol)) protocol,
  ];

  Map<String, String> get endpointMap => {for (final e in endpoints) e.protocol: e.url.text.trim()};

  String get typedKey => normalizeProviderKey(key.text);

  Map<String, String> get slotMap => {
    ..._otherSlots,
    for (final MapEntry(key: slot, value: field) in slots.entries)
      if (field.text.trim().isNotEmpty) slot: field.text.trim(),
  };

  static Map<String, String> pairsOf(List<PairDraft> pairs) => {
    for (final pair in pairs)
      if (pair.name.text.trim().isNotEmpty) pair.name.text.trim(): pair.value.text,
  };

  String get resolvedName {
    final typed = name.text.trim();
    if (typed.isNotEmpty) return typed;
    return preset?.name ?? channelHostOf(endpointMap) ?? endpointMap.values.firstOrNull ?? '';
  }

  String? get badEndpoint {
    for (final MapEntry(key: protocol, value: url) in endpointMap.entries) {
      if (url.isEmpty ? protocol != 'gemini' : Uri.tryParse(url)?.hasAuthority != true) return protocol;
    }
    return null;
  }

  String signature() => jsonEncode([
    name.text,
    note.text,
    key.text,
    [for (final e in endpoints) '${e.protocol}=${e.url.text}'],
    models,
    slotMap,
    authHeader,
    transport,
    channelEfforts,
    fallbackIds.toList()..sort(),
    pairsOf(headers),
    pairsOf(extraEnv),
  ]);

  void _dropEndpoints() {
    for (final endpoint in endpoints) {
      endpoint.url.dispose();
    }
    endpoints.clear();
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.removeListener(notifyListeners);
    }
    name.dispose();
    note.dispose();
    key.dispose();
    for (final field in slots.values) {
      field.dispose();
    }
    _dropEndpoints();
    for (final pair in [...headers, ...extraEnv]) {
      pair.dispose();
    }
    super.dispose();
  }
}
