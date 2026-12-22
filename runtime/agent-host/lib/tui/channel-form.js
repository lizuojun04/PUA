import { applyChannelEffort } from './dsh-effort.js';
import { button, check, choice, csv, field, form, jsonField, section, secret, toggle } from './form.js';

// Same editable service defaults as app/lib/state/model_channel_presets.dart.
const presets = {
  Custom: [{}],
  DeepSeek: [
    { anthropic: 'https://api.deepseek.com/anthropic', openai: 'https://api.deepseek.com' },
    'deepseek-flash[1m]',
    'deepseek',
  ],
  Anthropic: [{ anthropic: 'https://api.anthropic.com' }, '', 'anthropic'],
  OpenAI: [{ responses: 'https://api.openai.com/v1', openai: 'https://api.openai.com/v1' }, '', 'openai'],
  Gemini: [{ gemini: '' }, '', 'google'],
  OpenRouter: [{ openai: 'https://openrouter.ai/api/v1' }, '', 'openrouter'],
  Kimi: [
    { anthropic: 'https://api.moonshot.cn/anthropic', openai: 'https://api.moonshot.cn/v1' },
    'kimi-k3[1m]',
    'moonshotai-cn',
  ],
  'Zhipu GLM': [{ anthropic: 'https://open.bigmodel.cn/api/anthropic' }, 'glm-5.4[1m]', 'zai-coding-cn'],
  SiliconFlow: [{ openai: 'https://api.siliconflow.cn/v1' }],
};
const protocols = { anthropic: 'Anthropic', openai: 'OpenAI', responses: 'OpenAI Responses', gemini: 'Gemini' };
const slots = ['default', 'opus', 'sonnet', 'haiku', 'fast', 'subagent'];
const labels = (list) => Object.fromEntries(list.map((s) => [s, s]));
const matches = (a, b) => Object.keys(protocols).every((p) => a[p] === b[p]);

export async function editChannel(app, all, c = {}, configureModel) {
  const { channels, targets, dshEffortLevels = [] } = all;
  const saved = c.endpoints || {};
  const previous = new Set(c.uses);
  let channelId = c.id;
  let needsKey = !channelId || c.hasKey === false;
  let preset = Object.keys(presets).find((name) => matches(saved, presets[name][0])) || 'Custom';
  let available = c.models || [];
  const values = {
    preset,
    advanced: !!configureModel,
    levels: !!configureModel,
    effortModel: configureModel,
    name: c.name || '',
    note: c.note || '',
    ...saved,
    google: saved.gemini === '',
    transport: c.transport || (c.id ? 'direct' : 'gateway'),
    models: available.join(', '),
    auth: c.authHeader || 'auto',
    ...c.modelSlots,
    pi: c.piProvider || '',
    headers: c.headers ? JSON.stringify(c.headers) : '',
    env: c.extraEnv ? JSON.stringify(c.extraEnv) : '',
  };
  for (const [model, levels] of Object.entries(c.dshEfforts || {}))
    for (const level of levels) values['effort:' + level + ':' + model] = true;
  for (const agent of previous) values['use:' + agent] = true;
  const agents = targets.filter(
    (t) => previous.has(t.backend) || app.agents.some((a) => a.id === t.backend && a.installed),
  );
  const fallback = channels.filter((ch) => ch.id !== c.id);
  const order = [...new Set([...(c.fallbackIds || []), ...fallback.map((ch) => ch.id)])];
  for (const id of c.fallbackIds || []) values['fallback:' + id] = true;
  const effortModels = (v) => [
    ...new Set([v.default, ...csv(v.models)].filter(Boolean).map((s) => s.trim().replace(/\[1m\]$/i, ''))),
  ];
  function effortFields(v) {
    if (!dshEffortLevels.length) return [];
    const models = effortModels(v);
    if (!models.length) return [];
    if (!models.includes(v.effortModel)) v.effortModel = models[0];
    return [
      toggle('levels', 'DSH thinking effort', true),
      ...(v.levels
        ? [
            section('DSH · enable only levels supported by this model'),
            choice('effortModel', 'Model', labels(models), true),
            ...dshEffortLevels.map((level) => check('effort:' + level + ':' + v.effortModel, level)),
          ]
        : []),
    ];
  }
  function fields(v) {
    const selected = new Set(csv(v.models));
    const models = new Set(selected);
    if (v.default?.trim()) models.add(v.default.trim());
    v.primary = v.default?.trim() || models.values().next().value;
    const picks = [];
    if (v.choose && available.length) {
      const all = available.every((id) => selected.has(id));
      picks.push(button('allModels', all ? 'Clear all' : 'Select all'));
      available.forEach((model, i) => {
        v['pick:' + i] = selected.has(model);
        picks.push(check('pick:' + i, model, true));
      });
    }
    return [
      section('Basic info'),
      choice('preset', 'Preset', labels(Object.keys(presets)), true),
      field('name', 'Name', 'Channel name'),
      field('note', 'Note', 'Optional'),
      section('Endpoints · fill one or more'),
      ...Object.entries(protocols).map(([p, label]) => field(p, label, 'Base URL')),
      toggle('google', 'Use Google default for an empty Gemini URL'),
      secret('key', 'API key', needsKey ? 'Required · stored on Host' : 'Empty keeps the saved key'),
      section('Models'),
      field('models', 'Model IDs', 'Comma-separated · default first', {
        multiline: true,
        refresh: true,
        preview: selected.size > 1 ? selected.size + ' models · Enter to edit IDs' : undefined,
      }),
      // Moving the default to the front of the saved IDs must not reorder h/l navigation.
      ...(models.size > 1 ? [choice('primary', 'Default model', labels([...models].sort()), true)] : []),
      button('fetch', 'Fetch models'),
      ...(available.length ? [toggle('choose', 'Choose models · ' + available.length, true)] : []),
      ...picks,
      button('test', v.primary ? 'Test chat' : 'Test connection'),
      section('Routing'),
      choice('transport', 'Transport', { gateway: 'Gateway', direct: 'Direct' }),
      ...(agents.length ? [toggle('assign', 'Use with agents', true)] : []),
      ...(v.assign
        ? agents.map((t) => check('use:' + t.backend, app.agents.find((a) => a.id === t.backend)?.label || t.backend))
        : []),
      toggle('advanced', 'Advanced settings', true),
      ...(v.advanced
        ? [
            choice('auth', 'Auth header', labels(['auto', 'bearer', 'x-api-key', 'x-goog-api-key'])),
            field('pi', 'Pi provider', 'Optional'),
            secret('headers', 'Headers · JSON', 'Optional'),
            secret('env', 'Extra env · JSON', 'Optional'),
            ...effortFields(v),
            section('Model slots'),
            ...slots.map((k) => field(k, k, 'Optional', { refresh: k === 'default' })),
            ...(fallback.length
              ? [section('Fallback channels'), ...fallback.map((ch) => check('fallback:' + ch.id, ch.name))]
              : []),
          ]
        : []),
    ];
  }
  function source(v) {
    const endpoints = {};
    for (const p of Object.keys(protocols)) {
      const url = v[p]?.trim();
      if (url || (p === 'gemini' && v.google)) endpoints[p] = url || '';
    }
    if (!Object.keys(endpoints).length) throw Error('Enter an endpoint first');
    const key = v.key?.trim() || undefined;
    if (needsKey && !key) throw Error('Enter an API key');
    return { channelId, endpoints, key, authHeader: v.auth, headers: jsonField(v.headers || '{}', 'Headers') };
  }
  async function action(name, v) {
    if (name === 'preset') {
      if (!v.name.trim() || v.name === preset) v.name = v.preset === 'Custom' ? '' : v.preset;
      preset = v.preset;
      const [endpoints, models = '', pi = ''] = presets[preset];
      for (const p of Object.keys(protocols)) v[p] = endpoints[p] || '';
      Object.assign(v, { models, pi, google: endpoints.gemini === '', choose: false });
      available = csv(models);
    } else if (name === 'fetch') {
      const { models } = await app.call('channel-models', source(v));
      available = models;
      v.choose = available.length > 0;
      return { message: 'Fetched ' + available.length + ' models', focus: v.choose ? 'choose' : 'fetch', revealSection: true };
    } else if (name === 'choose' || name === 'assign') {
      return { revealSection: v[name] };
    } else if (name === 'primary') {
      v.models = [v.primary, ...csv(v.models).filter((m) => m !== v.primary)].join(', ');
      if (v.default?.trim()) v.default = v.primary;
    } else if (name === 'allModels') {
      const ids = new Set(csv(v.models));
      const all = available.every((id) => ids.has(id));
      for (const id of available) {
        if (all) ids.delete(id);
        else ids.add(id);
      }
      v.models = [...ids].join(', ');
    } else if (name === 'test') {
      const { endpoints, ...options } = source(v);
      const [protocol, baseUrl] = Object.entries(endpoints)[0];
      const model = v.default?.trim() || csv(v.models)[0];
      const result = await app.call('channel-test', { ...options, protocol, baseUrl, model, probe: model ? 'chat' : 'models' });
      const target = model || protocol;
      if (!result.ok) throw Error([target, result.error || 'Test failed', result.hint].filter(Boolean).join(' · '));
      return { message: target + ' · Connected · ' + result.latencyMs + ' ms' };
    } else if (name.startsWith('pick:')) {
      const model = available[Number(name.slice(5))];
      const set = new Set(csv(v.models));
      if (v[name]) set.add(model);
      else set.delete(model);
      v.models = [...set].join(', ');
    }
  }
  const efforts = await form(app.ui, {
    title: (c.id ? 'Edit channel' : 'Add a channel') + ' · ' + app.host,
    values,
    fields,
    focus: configureModel ? 'effortModel' : undefined,
    action,
    async submit(v) {
      if (!v.name.trim()) throw Error('Enter a channel name');
      const modelSlots = { ...c.modelSlots };
      for (const k of slots)
        if (v[k]?.trim()) modelSlots[k] = v[k].trim();
        else delete modelSlots[k];
      const spec = source(v);
      if (dshEffortLevels.length)
        spec.dshEfforts = Object.fromEntries(
          effortModels(v)
            .map((model) => [model, dshEffortLevels.filter((level) => v['effort:' + level + ':' + model])])
            .filter(([, levels]) => levels.length),
        );
      const { channel } = await app.call('channel-save', {
        ...spec,
        name: v.name.trim(),
        note: v.note.trim(),
        transport: v.transport,
        models: csv(v.models),
        modelSlots,
        piProvider: v.pi.trim() || undefined,
        extraEnv: jsonField(v.env || '{}', 'Extra env'),
        fallbackIds: order.filter((id) => v['fallback:' + id]),
      });
      channelId = channel.id;
      needsKey = false;
      v.key = '';
      for (const { backend } of agents) {
        const on = !!v['use:' + backend];
        if (on === previous.has(backend)) continue;
        try {
          await app.call('channel-use', { channelId, backend, on });
        } catch (e) {
          throw Error('Channel saved · ' + backend + ' assignment failed · ' + e.message);
        }
        if (on) previous.add(backend);
        else previous.delete(backend);
      }
      app.ui.notice('Channel saved · ' + v.name);
      if (previous.has('acp:dsh')) return spec.dshEfforts;
    },
  });
  if (efforts && app.key && app.agent === 'acp:dsh' && app.current?.activeChannel?.id === channelId) {
    const model = configureModel || app.modelName;
    const levels = efforts[model] || [];
    if (levels.length && (configureModel || levels.join() !== c.dshEfforts?.[model]?.join()))
      await applyChannelEffort(app, channelId, levels);
  }
}
