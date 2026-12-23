import 'package:dsh_client/dsh_client.dart';

import 'agent_known_state.dart' show acpDshBackendId;

typedef ChannelPreset = ({
  String id,
  String name,
  Map<String, String> endpoints,
  List<String> models,
  String? piProvider,
});

const channelPresets = <ChannelPreset>[
  (
    id: 'deepseek',
    name: 'DeepSeek',
    endpoints: {'anthropic': 'https://api.deepseek.com/anthropic', 'openai': 'https://api.deepseek.com'},
    models: ['deepseek-flash[1m]'],
    piProvider: 'deepseek',
  ),
  (
    id: 'anthropic',
    name: 'Anthropic',
    endpoints: {'anthropic': 'https://api.anthropic.com'},
    models: [],
    piProvider: 'anthropic',
  ),
  (
    id: 'openai',
    name: 'OpenAI',
    endpoints: {'responses': 'https://api.openai.com/v1', 'openai': 'https://api.openai.com/v1'},
    models: [],
    piProvider: 'openai',
  ),
  (id: 'gemini', name: 'Gemini', endpoints: {'gemini': ''}, models: [], piProvider: 'google'),
  (
    id: 'openrouter',
    name: 'OpenRouter',
    endpoints: {'openai': 'https://openrouter.ai/api/v1'},
    models: [],
    piProvider: 'openrouter',
  ),
  (
    id: 'kimi',
    name: 'Kimi',
    endpoints: {'anthropic': 'https://api.moonshot.cn/anthropic', 'openai': 'https://api.moonshot.cn/v1'},
    models: ['kimi-k3[1m]'],
    piProvider: 'moonshotai-cn',
  ),
  (
    id: 'zhipu',
    name: '智谱 GLM',
    endpoints: {'anthropic': 'https://open.bigmodel.cn/api/anthropic'},
    models: ['glm-5.4[1m]'],
    piProvider: 'zai-coding-cn',
  ),
  (
    id: 'siliconflow',
    name: '硅基流动',
    endpoints: {'openai': 'https://api.siliconflow.cn/v1'},
    models: [],
    piProvider: null,
  ),
];

const channelProtocols = ['anthropic', 'openai', 'responses', 'gemini'];

String channelProtocolLabel(String protocol) => switch (protocol) {
  'anthropic' => 'Anthropic',
  'responses' => 'OpenAI Responses',
  'gemini' => 'Gemini',
  _ => 'OpenAI',
};

const channelModelSlots = ['default', 'opus', 'sonnet', 'haiku', 'fast', 'subagent'];

const channelAuthHeaders = ['auto', 'bearer', 'x-api-key', 'x-goog-api-key'];

ChannelPreset? presetOfEndpoints(Map<String, String> endpoints) => channelPresets
    .where((preset) => preset.endpoints.length == endpoints.length)
    .where((preset) => preset.endpoints.entries.every((entry) => endpoints[entry.key] == entry.value))
    .firstOrNull;

ChannelPreset? presetOf(ModelChannel channel) => presetOfEndpoints(channel.endpoints);

bool _answers(String protocol, String url) => url.isNotEmpty || protocol == 'gemini';

bool channelCouldServe(
  ModelChannelTarget target, {
  required Map<String, String> endpoints,
  required String transport,
  required List<String> models,
  Map<String, String> modelSlots = const {},
  String? piProvider,
}) {
  if (!endpoints.entries.any((entry) => _answers(entry.key, entry.value))) return false;
  final named = models.isNotEmpty || (modelSlots['default']?.isNotEmpty ?? false);
  if (target.backend == acpDshBackendId || target.backend == 'dsh') return named;
  if (target.many) {
    return transport == 'gateway' ? named : piProvider != null || named;
  }
  if (transport == 'gateway' || target.nativeProtocol == 'multi') return true;
  final url = endpoints[target.nativeProtocol];
  return url != null && _answers(target.nativeProtocol, url);
}

bool channelTranslatesFor(ModelChannelTarget target, ModelChannel channel) =>
    channel.transport == 'gateway' &&
    target.nativeProtocol != 'multi' &&
    !channel.endpoints.containsKey(target.nativeProtocol);

String? channelHostOf(Map<String, String> endpoints) {
  for (final url in endpoints.values) {
    final host = Uri.tryParse(url)?.host;
    if (host != null && host.isNotEmpty) return host;
  }
  return null;
}
