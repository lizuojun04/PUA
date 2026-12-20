import { apiKeys, importMcp, mcpService } from './provider-tools.js';
import { connectorIds } from '../managed/connector-packages.js';
import { items, option } from './ui.js';
import { update } from './config.js';

export async function launchArgs(app, backend) {
  const { args } = await app.call('backend-launch-args', { backend });
  const label = app.agents.find((a) => a.id === backend).label;
  const value = await app.ui.prompt(label + ' · Launch arguments', args, {
    detail: 'Next process on ' + app.host + ' · clear to reset\nQuotes, backslash continuations and $HOME supported. Stored as plain text. No secrets.',
  });
  await app.call('backend-launch-args', { backend, args: value });
  app.ui.notice('Launch arguments saved · next process on ' + app.host);
}

export async function agents(app, id) {
  const { ui } = app;
  const list = async () => {
    app.agents = (await app.call('list', { refresh: true })).backends;
    app.showRecent();
  };
  const b = id ? app.agents.find((a) => a.id === id) : await ui.choose('Agents · ' + app.host, [
    ...app.agents.map((b) =>
      option(b.label, b, [b.status, b.version, b.activeChannel?.name].filter(Boolean).join(' · ')),
    ),
    option('Add custom ACP agent', 'custom'),
    option('Rescan', 'refresh'),
  ]);
  if (b === 'refresh') {
    await list();
    return agents(app);
  }
  if (b === 'custom') {
    const label = await ui.prompt('Agent name');
    const command = await ui.prompt('Executable');
    const args = JSON.parse(await ui.prompt('Arguments as JSON', '[]'));
    await app.call('custom-agent-add', { agent: { label, command, args } });
    return list();
  }
  const actions = {};
  if (b.installed)
    Object.assign(actions, { use: 'New chat', default: 'Set as default', login: 'Login', channel: 'Model channels' });
  if (['claude', 'codex', 'acp:agy', 'acp:pi'].includes(b.id)) actions.keys = 'API keys';
  actions.args = 'Launch arguments';
  if (b.install || (b.uninstallTarget && b.installed)) actions.install = b.installed ? 'Update package' : 'Install';
  if (b.uninstallTarget) actions.uninstall = 'Uninstall · ' + b.uninstallTarget;
  if (b.externalEnabled !== undefined) actions.enable = b.externalEnabled ? 'Disable in PUA' : 'Enable in PUA';
  if (b.custom) actions.remove = 'Remove from PUA';
  else actions.path = 'Set executable path';
  const choice = await ui.choose(b.label, items(actions), b.path || b.hint || b.diagnostic || '');
  const backend = b.id;
  switch (choice) {
    case 'keys': return apiKeys(app, backend);
    case 'args':
      return launchArgs(app, backend);
    case 'use':
      app.defaults = {};
      app.agent = backend;
      app.home();
      return;
    case 'default':
      update(app.prefs, { defaultAgent: backend });
      return;
    case 'login':
      return login(app, backend);
    case 'channel':
      return channels(app, backend);
    case 'install':
      await ui.confirm('Install or update ' + b.label + ' on ' + app.host + '?');
      ui.notice('Installing ' + b.label);
      await app.call('install', { backend });
      break;
    case 'uninstall':
      await ui.confirm('Uninstall ' + b.label + ' on ' + app.host + '?', b.uninstallTarget);
      await app.call('uninstall', { backend, target: b.uninstallTarget });
      break;
    case 'remove':
      await ui.confirm('Remove ' + b.label + '?');
      await app.call('custom-agent-remove', { backend });
      break;
    case 'enable':
      await app.call('external-enabled', { backend, enabled: !b.externalEnabled });
      break;
    case 'path':
      await app.call('backend-path-set', {
        backend,
        path: (await ui.prompt('Path · empty for automatic', b.overridePath)) || null,
      });
      break;
  }
  await list();
  ui.notice('Agent settings saved');
}

export async function login(app, backend = app.agent) {
  const { ui } = app;
  const auth = (action, opts) => app.call('auth', { backend, action, ...opts });
  let state;
  try {
    state = await auth('status');
  } catch (e) {
    if (app.key && backend === app.agent && app.caps.auth?.login) {
      await ui.confirm('Sign in to ' + backend + '?');
      return ui.view('Login', await app.call('auth', { action: 'login' }));
    }
    throw e;
  }
  for (;;) {
    const { loginId, providers, url, code, state: phase, prompt } = state;
    const active = ['waiting', 'starting'].includes(phase);
    const actions = active
      ? { ...(state.input === 'code' || prompt ? { submit: 'Submit code' } : {}), status: 'Check again', cancel: 'Cancel login' }
      : { login: 'Sign in', status: 'Refresh status', ...(providers ? { logout: 'Sign out' } : {}) };
    const action = await ui.choose(
      (app.agents.find((b) => b.id === backend)?.label || backend) + ' · ' + (phase || state.auth || 'Login'),
      items(actions),
      [state.command, url, code, prompt?.message, state.message, state.error?.message || state.error]
        .filter(Boolean)
        .join('\n'),
    );
    const opts = active ? { loginId } : {};
    if (action === 'logout') await ui.confirm('Sign out on ' + app.host + '?');
    if (providers?.length && ['login', 'logout'].includes(action))
      opts.provider = await ui.choose(
        'Provider',
        providers.map((p) => option(p.name || p.id, p.id)),
      );
    if (action === 'submit') opts.code = await ui.prompt(prompt?.message || 'Authorization code', '', { secret: true });
    state = await auth(action, opts);
  }
}

async function editChannel(app, c = {}) {
  const { ui } = app;
  const name = await ui.prompt('Channel name', c.name);
  const transport = await ui.choose('Transport', items({ gateway: 'Gateway', direct: 'Direct' }));
  const endpoints = { ...c.endpoints };
  do {
    const protocol = await ui.choose(
      'Endpoint · ' + Object.keys(endpoints).join(', '),
      items({
        openai: 'OpenAI',
        responses: 'OpenAI Responses',
        anthropic: 'Anthropic',
        gemini: 'Gemini',
        ...(Object.keys(endpoints).length ? { done: 'Continue' } : {}),
      }),
    );
    if (protocol === 'done') break;
    const url = await ui.prompt('Endpoint URL', endpoints[protocol]);
    if (url) endpoints[protocol] = url;
    else delete endpoints[protocol];
  } while (true);
  const key = (await ui.prompt(c.id ? 'API key · empty to keep' : 'API key', '', { secret: true })) || undefined;
  const input = await ui.prompt('Models · comma-separated, default first', (c.models || []).join(', '));
  const models = input
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  await app.call('channel-save', { ...c, channelId: c.id, name, transport, endpoints, key, models });
}

export async function channels(app, backend = app.agent) {
  const { ui } = app;
  for (;;) {
    const { channels, targets } = await app.call('channels');
    const id = targets.find((t) => t.backend === backend)?.active;
    const c = await ui.choose('Channels · ' + (backend || app.host), [
      option('Official login', null, id ? '' : '✓'),
      ...channels.map((c) => option((c.id === id ? '✓ ' : '') + c.name, c, c.uses.join(' · '))),
      option('+ Add channel', 'new'),
      option('Gateway status', 'gateway'),
    ]);
    if (c === 'gateway') return ui.view('Gateway status', await app.call('gateway-status'), 'code:json');
    if (c === 'new') {
      await editChannel(app);
      continue;
    }
    if (!c) {
      await app.call('channel-use', { backend, channelId: null });
      await app.refresh();
      return;
    }
    const op = await ui.choose(
      c.name,
      items({
        use: 'Use for ' + backend,
        assign: 'Assign to agent',
        test: 'Test connection',
        models: 'Discover models',
        edit: 'Edit',
        remove: 'Remove',
      }),
      c.models.join(' · '),
    );
    const channelId = c.id;
    if (op === 'edit') {
      await editChannel(app, c);
      continue;
    }
    if (op === 'remove') {
      await ui.confirm('Remove ' + c.name + '?');
      await app.call('channel-remove', { channelId });
      continue;
    }
    if (op === 'models') return ui.view(c.name, await app.call('channel-models', { channelId }), 'code:json');
    if (op === 'test') {
      await ui.view(c.name, await app.call('channel-test', { channelId }));
      continue;
    }
    const agent =
      op === 'use'
        ? backend
        : await ui.choose(
            'Toggle agent',
            app.agents
              .filter((a) => c.fits.includes(a.id) || c.uses.includes(a.id))
              .map((a) => option((c.uses.includes(a.id) ? '✓ ' : '') + a.label, a.id)),
          );
    await app.call('channel-use', { channelId, backend: agent, on: op === 'use' || !c.uses.includes(agent) });
    await app.refresh();
    ui.notice('Updated for new sessions');
    if (op === 'use') return;
  }
}

const localized = (s) => (typeof s === 'string' ? s : s?.en || s?.zh);
async function connector(app, id) {
  const { ui } = app;
  const request = (op, args) => app.call('runtime', { runtime: { action: 'connectors', op, id, ...args } });
  let data = await request('list');
  for (;;) {
    const row = data.installed.find((c) => c.id === id);
    const a = row?.account,
      actions = [];
    if (!row) actions.push(option('Install', 'install'));
    else {
      for (const button of a?.display?.buttons || []) {
        if (button.command?.operation)
          actions.push(option(localized(button.label) || button.command.operation, button.command));
      }
      if (a?.operation) actions.push(option('Cancel sign-in', 'cancel'));
      if (row.enabled) actions.push(option('Agent access', 'access'));
      actions.push(
        option('Refresh', 'list'),
        option(row.enabled ? 'Disable' : 'Enable', row.enabled ? 'disable' : 'enable'),
        option('Uninstall', 'uninstall'),
      );
    }
    const op = await ui.choose(
      id + ' · ' + (a?.display?.phase || 'Official connector'),
      actions,
      [a?.operation?.authorizationUrl, localized(a?.result?.notice)].filter(Boolean).join('\n'),
    );
    if (op === 'access') return access(app, 'official_' + id);
    if (op === 'uninstall' || op.operation) await ui.confirm((op.operation || op) + ' · ' + id + '?');
    data = await request(op.operation ? 'start' : op, {
      key: a?.key,
      operation: op.operation,
      requestId: a?.operation?.id,
    });
  }
}

async function editMcp(app, row) {
  const { ui } = app;
  const name = row?.name || (await ui.prompt('Server name'));
  const revision = row?.revision;
  let settings;
  if (row) ({ settings } = await app.call('runtime', { runtime: { action: 'mcp-settings', name, revision } }));
  else {
    const transport = await ui.choose('Transport', items({ stdio: 'Command', 'streamable-http': 'HTTP' }));
    settings =
      transport === 'stdio'
        ? {
            transport,
            command: await ui.prompt('Executable'),
            args: JSON.parse(await ui.prompt('Arguments as JSON', '[]')),
          }
        : { transport, url: await ui.prompt('Server URL') };
  }
  if (row || (await ui.choose('Server settings', [option('Keep basic settings', false), option('Edit JSON', true)]))) {
    const { env, headers, ...publicOptions } = settings;
    settings = { env, headers, ...JSON.parse(await ui.edit(name, JSON.stringify(publicOptions, null, 2))) };
    const field = settings.transport === 'stdio' ? 'env' : 'headers';
    if (await ui.choose('Credentials', [option('Keep saved values', false), option('Replace ' + field, true)])) {
      const value = await ui.prompt(field + ' as JSON', '', { secret: true });
      settings[field] = JSON.parse(value);
    }
  }
  await ui.confirm('Save MCP · ' + name + ' on ' + app.host + '?');
  await app.call('runtime', { runtime: { action: 'mcp', name, revision, settings } });
  return access(app, name);
}
async function access(app, name) {
  const { ui } = app;
  const row = (await app.call('mcp-access')).servers.find((s) => s.name === name);
  if (!row?.available) throw Error('Server unavailable · ' + name);
  const grants = new Set(row.agents);
  let shared = row.shared;
  for (;;) {
    const rows = app.agents
      .filter((b) => b.installed || grants.has(b.id))
      .map((b) => option((grants.has(b.id) ? '✓ ' : '  ') + b.label, b.id));
    if (row.localHttp) rows.push(option('Local service', ':service', row.supervised ? 'Managed' : 'Manual'));
    if (row.source !== 'official') rows.push(option((shared ? '✓ ' : '  ') + 'Shared process', ':share'));
    if (row.source === 'mobile')
      rows.push(...items({ ':edit': 'Edit', ':update': 'Update package', ':delete': 'Delete' }));
    const action = await ui.choose(name + ' · Agent access', [...rows, option('Save', ':save')], row.source);
    if (action === ':share') {
      shared = !shared;
      continue;
    }
    if (action === ':service') return mcpService(app, row);
    if (action === ':edit') return editMcp(app, row);
    if (action === ':save') {
      await app.call('mcp-access-set', { name, version: row.version, agents: [...grants], shared });
      return ui.notice('MCP access saved');
    }
    if ([':delete', ':update'].includes(action)) {
      await ui.confirm(action.slice(1) + ' · ' + name + '?');
      return app.call('runtime', {
        runtime: { action: action === ':delete' ? 'mcp' : 'mcp-update', name, revision: row.revision },
      });
    }
    if (grants.has(action)) grants.delete(action);
    else grants.add(action);
  }
}
export async function mcp(app) {
  const choice = await app.ui.choose('Connectors and MCP', [
    option('Servers and agent access', ':access'),
    ...(app.key ? [option('Current session', ':session')] : []),
    option('+ Add MCP server', ':add'),
    option('Import from CLI', ':import'),
    option('Official connectors', ':official'),
  ]);
  if (choice === ':session') return (await import('./session-tools.js')).sessionTool(app, 'servers');
  if (choice === ':import') return importMcp(app);
  if (choice === ':add') return editMcp(app);
  if (choice === ':official')
    return connector(
      app,
      await app.ui.choose(
        'Official connectors',
        connectorIds.map((id) => option(id, id)),
      ),
    );
  const { servers } = await app.call('mcp-access');
  const rows = servers.map(s => option(s.name, s.name, s.agents.join(' · ')));
  return access(app, await app.ui.choose('Servers and agent access', rows));
}
