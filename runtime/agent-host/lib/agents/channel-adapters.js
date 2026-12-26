const routes = new Map([
  ['claude', { storage: 'key', protocol: 'anthropic' }],
  ['codex', { storage: 'key', protocol: 'responses', gateway: 'v1Url' }],
  ['acp:agy', { storage: 'key', protocol: 'gemini', implicitEndpoint: true }],
  ['acp:pi', { storage: 'providers' }],
  ['acp:gemini', { storage: 'binding', protocol: 'gemini' }],
  ['acp:opencode', { storage: 'binding' }],
  ['acp:qwen', { storage: 'binding', protocol: 'openai' }],
  ['acp:kimi', { storage: 'binding', protocol: 'openai', requiresModel: true }],
  ['acp:zcode', { storage: 'binding', protocol: 'openai', requiresModel: true }],
  ['acp:dsh', { storage: 'binding', protocol: 'openai', requiresModel: true, anyEndpoint: true }],
  ['dsh', { storage: 'binding', protocol: 'openai', requiresModel: true, anyEndpoint: true }],
]);

export const CHANNEL_TARGETS = [...routes.keys()];
export const credentialTargets = CHANNEL_TARGETS.filter(id => routes.get(id).storage !== 'binding');
export const channelAdapter = id => routes.get(id) ?? (id.startsWith('acp:custom-') ? { storage: 'binding' } : undefined);
export const nativeProtocolOf = id => channelAdapter(id)?.protocol ?? 'multi';
