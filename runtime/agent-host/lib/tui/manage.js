import { availableAgent } from './labels.js';
import { checkUpdates, installDetails, maintenance } from './harness-updates.js';
import { editChannel } from './channel-form.js';
import { copyText } from './clipboard.js';
import { field, form, jsonField } from './form.js';
import { addMcp, mcpServers } from './mcp.js';
import { apiKeys, mcpService, mcpForm } from './provider-tools.js';
import { connectorIds } from '../managed/connector-packages.js';
import { grouped, cancel, items, option } from './ui.js';
import { update } from './config.js';
import { pluginCatalog } from './plugin-catalog.js';
import { installation } from './installation.js';

export async function launchArgs(app, backend) {
  const { args } = await app.call('backend-launch-args', { backend });
  const label = app.agents.find((a) => a.id === backend).label;
  const value = await app.ui.prompt(label + ' · Launch arguments', args, {
    detail:
      'Next process on ' +
      app.host +
      ' · clear to reset\nQuotes, backslash continuations and $HOME supported. Stored as plain text. No secrets.',
  });
  await app.call('backend-launch-args', { backend, args: value });
  app.ui.notice('Launch arguments saved · next process on ' + app.host);
}

function agentRows(agents, updates) {
  const width = Math.max(...agents.map((b) => b.status?.length || 0));
  return agents.map((b) => {
    const release = updates?.get(b.id);
    const label = [b.label, b.activeChannel?.name, b.maintenance || (release?.available && '↑ ' + release.latest)].filter(Boolean).join(' · ');
    return option(label, b, (b.version || 'none') + ' · ' + (b.status || '').padEnd(width));
  });
}

export async function agents(app, id) {
  const { ui } = app;
  const list = async () => {
    const link = app.link;
    const { backends } = await app.call('list', { refresh: true });
    if (app.link !== link) return;
    app.agents = link.agents = backends;
    await app.refreshRecent();
    app.showRecent();
  };
  if (id)
    return agentDetails(
      app,
      app.agents.find((a) => a.id === id),
      list,
    );
  const cursor = {};
  for (;;) {
    const result = await ui.menu(
      'Agents · ' + app.host,
      () => grouped(
        agentRows(app.agents, app.link?.updates),
        items({ check: 'Check for updates', custom: 'Add custom ACP agent', refresh: 'Rescan' }),
      ),
      (b) => (b === 'refresh' || b === 'check' ? b : agentDetails(app, b, list)),
      '',
      cursor,
    );
    if (result === 'check') {
      const updates = await checkUpdates(app, true);
      const failed = updates.filter(u => u.error).length;
      ui.notice(updates.filter(u => u.available).length + ' updates available' + (failed ? ' · ' + failed + ' checks failed' : ''));
      continue;
    }
    if (result !== 'refresh') return result;
    await list();
  }
}

async function agentDetails(app, b, list) {
  const { ui } = app;
  if (b === 'custom') {
    await form(ui, {
      title: 'Add custom ACP agent · ' + app.host,
      values: { args: '[]' },
      fields: [field('label', 'Agent name'), field('command', 'Executable'), field('args', 'Arguments · JSON', '[]')],
      submit: ({ label, command, args }) =>
        app.call('custom-agent-add', { agent: { label, command, args: jsonField(args, 'Arguments') } }),
    });
    return list();
  }
  const current = () => app.agents.find((a) => a.id === b.id);
  const release = app.link?.updates?.get(b.id);
  const origin = release?.source === 'managed' ? 'PUA managed' : 'External installation';
  const versions = [release?.current || b.version, release?.available && release.latest].filter(Boolean).join(' → ');
  return ui.menu(
    b.label,
    () => agentActions(current(), app),
    (choice) => agentAction(app, current(), list, choice),
    [app.link?.info?.updatePending && 'Host update pending · New features will be available after active sessions disconnect.',
      release && [origin, versions].filter(Boolean).join(' · '), b.executablePath || b.path || b.hint || b.diagnostic]
      .filter(Boolean).join('\n'),
  );
}

function agentActions(b, app) {
  const actions = {}, maintenance = {}, settings = {};
  const features = b.features ?? {};
  const sessionLogin = app.key && app.agent === b.id && app.caps.auth?.login;
  if (availableAgent(b)) {
    actions.default = 'Set as default';
    if (features.nativePlugins?.length) actions.plugins = 'Native plugins';
    if (features.hostLogin || sessionLogin) actions.login = 'Login';
    else if (features.loginHint) actions.loginHelp = 'Login · Host CLI';
    if (features.logout) actions.logout = 'Logout';
    if (features.channelBinding) actions.channel = 'Channel binding';
  }
  if (features.supportsApiKey && b.enabled !== false) actions.keys = 'API keys';
  if (!features.bundled && b.enabled !== false) actions.args = 'Launch arguments';
  if (b.install) maintenance.install = b.install.version === 'latest' ? 'Install latest' : 'Install';
  if (b.verifiedVersion) maintenance.verified = 'Install verified · ' + b.verifiedVersion;
  if (b.versioned) maintenance.version = 'Install specific version';
  if (availableAgent(b) && !features.bundled) {
    maintenance.check = 'Check for updates';
    const update = app.link?.updates?.get(b.id);
    if (update?.available && update.canUpdate) maintenance.update = 'Update package';
    maintenance.reload = 'Reload runtime';
  }
  if (b.uninstallTarget) maintenance.uninstall = 'Uninstall · ' + b.uninstallTarget;
  if (b.enabled !== undefined) settings.enable = b.enabled ? 'Disable in PUA' : 'Enable in PUA';
  if (b.custom) settings.remove = 'Remove from PUA';
  if (features.executableOverride && b.enabled !== false) settings.path = 'Set executable path';
  return grouped(items(actions), items(maintenance), items(settings));
}

async function logout(app, b, list) {
  const { ui, link } = app;
  const auth = (action, provider) => app.call('auth', { backend: b.id, action, ...(provider && { provider }) });
  let provider;
  if (b.features.logout === 'provider') {
    const { providers } = await auth('status');
    if (link !== app.link) throw cancel;
    const accounts = providers.filter(p => p.state === 'ready' && p.via === 'oauth');
    if (!accounts.length) return ui.view('Logout', 'No signed-in accounts on ' + app.host);
    provider = await ui.choose('Logout · ' + b.label, accounts.map(p => option(p.name || p.id, p.id)));
  }
  await ui.confirm('Logout · ' + b.label + ' on ' + app.host + '?', [
    provider, 'Sign out of the official account. PUA API keys and channels are unchanged.',
    b.features.logoutNotice === 'sharedSecrets' && 'The CLI may also remove saved MCP logins and plugin secrets.',
  ].filter(Boolean).join('\n'));
  if (link !== app.link) throw cancel;
  ui.busy('Signing out · ' + b.label);
  await auth('logout', provider);
  if (link !== app.link) throw cancel;
  await list();
  ui.notice('Signed out · ' + b.label);
}

async function agentAction(app, b, list, choice) {
  const { ui } = app;
  const backend = b.id;
  switch (choice) {
    case 'keys':
      return apiKeys(app, backend, b.features.apiKeyForm);
    case 'plugins': {
      const rows = b.features.nativePlugins.map(verb =>
        option(verb.id[0].toUpperCase() + verb.id.slice(1).replaceAll('-', ' '), verb));
      return ui.menu(b.label + ' · Native plugins', rows, async ({ id: action, needsTarget, catalog }) => {
        if (catalog) return pluginCatalog(app, b, catalog);
        let target;
        if (needsTarget) {
          target = await ui.prompt(b.label + ' · ' + action + ' · Target');
          if (!target) throw cancel;
          await ui.confirm(b.label + ' · ' + action + ' ' + target + ' on ' + app.host + '?');
        }
        const { output } = await app.call('backend-plugin', { backend, action, target });
        return ui.view(b.label + ' · ' + action, output || 'Done', 'text');
      });
    }
    case 'args':
      return launchArgs(app, backend);
    case 'default':
      await app.call('preferences', { changes: { defaultAgent: backend } });
      return;
    case 'loginHelp':
      return ui.view('Login · ' + app.host, b.features.loginHint, 'text');
    case 'logout':
      return logout(app, b, list);
    case 'login':
      return login(app, backend);
    case 'channel':
      return bindChannel(app, b);
    case 'update':
    case 'check':
    case 'reload':
    case 'version':
    case 'verified':
      return maintenance(app, b, list, choice);
    case 'install':
    case 'uninstall': {
      const remove = choice === 'uninstall';
      const action = remove ? 'Uninstall' : 'Install';
      const link = app.link;
      await ui.confirm(action + ' ' + b.label + ' on ' + app.host + '?',
        remove ? b.uninstallTarget : installDetails(b, b.install.version));
      if (link !== app.link) throw cancel;
      return installation(
        app,
        b.label,
        report => remove
          ? app.call('uninstall', { backend, target: b.uninstallTarget }, report)
          : app.call('install', { backend }, report),
        remove ? 'Uninstall' : 'Install',
        () => link === app.link && list(),
      );
    }
    case 'remove':
      await ui.confirm('Remove ' + b.label + '?');
      await app.call('custom-agent-remove', { backend });
      break;
    case 'enable':
      await app.call('backend-enabled', { backend, enabled: !b.enabled });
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
  const b = app.agents.find(agent => agent.id === backend);
  if (b?.features && !b.features.hostLogin && app.key && backend === app.agent && app.caps.auth?.login) {
    await ui.confirm('Sign in to ' + b.label + '?');
    return ui.view('Login', await app.call('auth', { action: 'login' }));
  }
  if (b?.features?.loginHint)
    return ui.view('Login · ' + app.host, b.features.loginHint, 'text');
  let state, feedback;
  const cursor = {};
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
    const target = active && typeof url === 'string' && url.startsWith('https://') && URL.canParse(url)
      ? new URL(url) : null;
    const canSubmit = state.input === 'code' || prompt;
    const actions = active
      ? {
          ...(target ? { open: 'Open in browser', copy: 'Copy login URL' } : {}),
          ...(canSubmit ? { submit: 'Submit code' } : {}),
          status: 'Check again',
          cancel: 'Cancel login',
        }
      : { login: 'Sign in', status: 'Refresh status', ...(b?.features?.logout ? { logout: 'Logout' } : {}) };
    state = await ui.menu(
      (app.agents.find((b) => b.id === backend)?.label || backend) + ' · ' + (phase || state.auth || 'Login'),
      items(actions),
      async (action) => {
        feedback = undefined;
        if (action === 'open' || action === 'copy') {
          if (action === 'copy') {
            feedback = await copyText(ui, url, 'login URL');
          } else {
            try {
              await app.external(url);
              feedback = 'Opened login URL in local browser';
            } catch {
              feedback = 'Could not open local browser. Use Copy login URL instead.';
              cursor.anchor = 'copy';
              cursor.value = '';
              return state;
            }
          }
          cursor.anchor = canSubmit ? 'submit' : 'status';
          cursor.value = '';
          return state;
        }
        const opts = active ? { loginId } : {};
        if (action === 'logout') {
          await logout(app, b, () => app.refresh());
          return auth('status');
        }
        if (providers?.length && action === 'login')
          opts.provider = await ui.choose(
            'Provider',
            providers.map((p) => option(p.name || p.id, p.id)),
          );
        if (action === 'submit')
          opts.code = await ui.prompt(prompt?.message || 'Authorization code', '', { secret: true });
        if (app.agents.find(b => b.id === backend)?.features?.signOutBeforeLogin && action === 'login' && state.auth === 'ok') {
          await ui.confirm('Sign in again on ' + app.host + '?',
            'The agent will sign out first. Finish active tasks before signing in again.');
          opts.force = true;
        }
        return auth(action, opts);
      },
      [state.command, target && (target.search || target.hash ? target.origin : url), code,
        prompt?.message, state.message, state.error?.message || state.error, feedback]
        .filter(Boolean)
        .join('\n'),
      cursor,
    );
  }
}

async function bindChannel(app, agent) {
  const backend = agent.id;
  const { channels, targets } = await app.call('channels');
  const target = targets.find(t => t.backend === backend);
  if (!target) throw Error(agent.label + ' does not support model channels');
  const bound = new Set(channels.filter(c => c.uses.includes(backend)).map(c => c.id));
  const available = channels.filter(c => c.fits.includes(backend) || bound.has(c.id));
  const rows = grouped(
    [option('Official login', null)],
    available.map(c => option(c.name, c.id, c.hasKey === false ? 'API key required' : '')),
  );
  const selected = rows.findIndex(r => r.value === target.active);
  for (const row of rows) {
    const active = row.value === target.active || bound.has(row.value);
    row.label = (active ? '✓ ' : '  ') + row.label;
  }
  const multiple = target.mode === 'many';
  const detail = multiple ? 'Enter toggles a channel. Official login clears all bindings.'
    : selected < 0 ? 'Using a separate API key.' : '';
  const channelId = await app.ui.choose('Channel binding · ' + agent.label, rows,
    [detail, 'Applies to new sessions on ' + app.host].filter(Boolean).join(' '), { selected: Math.max(0, selected) });
  if (channelId === target.active && !multiple) return;
  const on = channelId !== null && !(multiple && bound.has(channelId));
  await app.call('channel-use', { backend, channelId, on });
  await app.refresh();
  app.ui.notice('Updated for new sessions');
}

export async function channels(app) {
  const { ui } = app;
  const cursor = {};
  for (;;) {
    const all = await app.call('channels');
    const refresh = await ui.menu(
      'Model channels · ' + app.host,
      () => grouped(
        all.channels.map(c => option(c.name, c, c.hasKey === false ? 'API key required' : agentSummary(c.uses))),
        items({ new: '+ Add channel', gateway: 'Gateway status' }),
      ),
      (c) => channelOptions(app, c, all),
      '',
      cursor,
    );
    if (!refresh) return;
  }
}
function agentSummary(ids) {
  return ids.length > 2 ? ids.length + ' agents' : ids.join(' · ');
}

async function assignChannel(app, all, channel) {
  const cursor = {};
  for (;;) {
    const agents = app.agents.filter((a) => channel.fits.includes(a.id) || channel.uses.includes(a.id));
    const backend = await app.ui.choose(
      'Toggle agent',
      agents.map((a) => option(a.label, a.id, channel.uses.includes(a.id) ? '✓' : '')),
      'Enter toggles immediately · h or Esc back',
      { cursor },
    );
    const result = await app.call('channel-use', { channelId: channel.id, backend, on: !channel.uses.includes(backend) });
    all.channels = result.channels;
    all.targets = result.targets;
    channel = all.channels.find((c) => c.id === channel.id);
    await app.refresh();
  }
}

async function channelOptions(app, c, all) {
  const { ui } = app;
  if (c === 'gateway') return ui.view('Gateway status', await app.call('gateway-status'), 'code:json');
  if (c === 'new') {
    await editChannel(app, all);
    await app.refresh();
    return true;
  }
  const model = c.modelSlots?.default || c.models[0];
  return ui.menu(
    c.name,
    grouped(
      items({
        assign: 'Assign to agent',
        test: model ? 'Test chat · ' + model : 'Test connection',
        ...(c.models.length ? { saved: 'Saved models · ' + c.models.length } : {}),
        models: 'Discover models',
      }),
      items({ edit: 'Edit', remove: 'Remove' }),
    ),
    async (op) => {
      const channelId = c.id;
      const current = all.channels.find((row) => row.id === channelId);
      if (op === 'edit') {
        await editChannel(app, all, current);
        await app.refresh();
        return true;
      }
      if (op === 'remove') {
        await ui.confirm('Remove ' + c.name + '?');
        await app.call('channel-remove', { channelId });
        return true;
      }
      if (op === 'models' || op === 'saved') {
        const models = op === 'saved' ? c.models : (await app.call('channel-models', { channelId })).models;
        await ui.view(c.name + ' · ' + models.length, models.join('\n'), 'grid');
        throw cancel;
      }
      if (op === 'test') {
        const result = await app.call('channel-test', { channelId, probe: model ? 'chat' : 'models' });
        const status = result.ok ? 'Connected · ' + result.latencyMs + ' ms' : [result.error, result.hint].filter(Boolean).join(' · ');
        await ui.view(c.name, [model, status].filter(Boolean).join(' · '));
        throw cancel;
      }
      if (op === 'assign') return assignChannel(app, all, current);
    },
    '',
    {},
    { grid: c.models },
  );
}

const localized = (s) => (typeof s === 'string' ? s : s?.en);
async function connector(app, id) {
  const { ui } = app;
  const request = (op, args) => app.call('runtime', { runtime: { action: 'connectors', op, id, ...args } });
  let data = await request('list');
  const cursor = {};
  for (;;) {
    const row = data.installed.find((c) => c.id === id);
    const a = row?.account;
    const account = [], actions = [];
    if (!row) actions.push(option('Install', 'install'));
    else {
      for (const button of a?.display?.buttons || []) {
        if (button.command?.operation)
          account.push(option(localized(button.label) || button.command.operation, button.command));
      }
      if (a?.operation) account.push(option('Cancel sign-in', 'cancel'));
      if (row.enabled) account.push(option('Agent access', 'access'));
      actions.push(
        option('Refresh', 'list'),
        option(row.enabled ? 'Disable' : 'Enable', row.enabled ? 'disable' : 'enable'),
        option('Uninstall', 'uninstall'),
      );
    }
    const op = await ui.choose(
      id + ' · ' + (a?.display?.phase || 'Official connector'),
      grouped(account, actions),
      [a?.operation?.authorizationUrl, localized(a?.result?.notice)].filter(Boolean).join('\n'),
      { cursor },
    );
    try {
      if (op === 'access') return await access(app, 'official_' + id);
      if (op === 'uninstall' || op.operation) await ui.confirm((op.operation || op) + ' · ' + id + '?');
      if (op === 'install' || op === 'uninstall') {
        await installation(
          app,
          id,
          async () => {
            data = await request(op);
          },
          op === 'uninstall' ? 'Uninstall' : 'Install',
        );
        continue;
      }
      data = await request(op.operation ? 'start' : op, {
        key: a?.key,
        operation: op.operation,
        requestId: a?.operation?.id,
      });
    } catch (e) {
      if (e !== cancel) throw e;
    }
  }
}

async function access(app, name, cursor = {}) {
  const { ui } = app;
  const row = (await app.call('mcp-access')).servers.find((s) => s.name === name);
  if (!row?.available) throw Error('Server unavailable · ' + name);
  const grants = new Set(row.agents);
  let shared = row.shared;
  for (;;) {
    const agents = app.agents
      .filter((b) => !row.excludedAgents?.includes(b.id) && (availableAgent(b) || grants.has(b.id)))
      .map((b) => option((grants.has(b.id) ? '✓ ' : '  ') + b.label, b.id));
    const rows = [];
    if (row.localHttp) rows.push(option('Local service', ':service', row.supervised ? 'Managed' : 'Manual'));
    if (row.shareable !== false) rows.push(option((shared ? '✓ ' : '  ') + 'Shared process', ':share'));
    const actions = row.source === 'mobile'
      ? items({ ':edit': 'Edit', ':update': 'Update package', ':delete': 'Delete' }) : [];
    const choices = grouped(agents, rows, actions, [option('Save', ':save')]);
    const action = await ui.choose(name + ' · Agent access', choices, row.source, { cursor });
    if (action === ':share') {
      shared = !shared;
      continue;
    }
    try {
      if (action === ':service') return await mcpService(app, row);
      if (action === ':edit') {
        await mcpForm(app, row);
        return access(app, name, cursor);
      }
      if ([':delete', ':update'].includes(action)) {
        await ui.confirm(action.slice(1) + ' · ' + name + '?');
        return app.call('runtime', {
          runtime: { action: action === ':delete' ? 'mcp' : 'mcp-update', name, revision: row.revision },
        });
      }
    } catch (e) {
      if (e !== cancel) throw e;
      continue;
    }
    if (action === ':save') {
      await app.call('mcp-access-set', { name, version: row.version, agents: [...grants], shared });
      return ui.notice('MCP access saved · pua_mcp updated');
    }
    if (grants.has(action)) grants.delete(action);
    else grants.add(action);
  }
}
export async function mcp(app) {
  return app.ui.menu(
    'Connectors and MCP',
    [
      option('Servers and agent access', ':access'),
      option('+ Add MCP server', ':add'),
      option('Official connectors', ':official'),
    ],
    (choice) => openMcp(app, choice),
  );
}
async function openMcp(app, choice) {
  if (choice === ':add') return access(app, await addMcp(app));
  if (choice === ':official')
    return app.ui.menu(
      'Official connectors',
      connectorIds.map((id) => option(id, id)),
      (id) => connector(app, id),
    );
  return mcpServers(app, (name) => access(app, name));
}
