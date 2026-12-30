import { action, done, panel, select, text } from '../../session-panels.js';

export function accounts(api, { idle, refresh }) {
  const title = 'Accounts and workspaces';
  const reload = action('refresh', 'Refresh accounts');
  const list = async () => {
    const { sessions, supportsChatgptAccountSwitching: canAdd } = await api.call('accountSession/list', {});
    const options = new Map(), rows = [];
    for (const session of sessions) {
      const user = session.displayName || session.email || 'Login ' + (rows.length + 1);
      rows.push([user, session.isActive ? 'Active' : 'Saved', String(session.workspaces.length)]);
      if (!canAdd && !session.isActive) continue;
      for (const w of session.workspaces) {
        if (w.isDeactivated) continue;
        const selected = session.isActive && w.accountId === session.selectedWorkspaceAccountId;
        options.set((options.size + 1) + ' · ' + user + ' · ' + (w.name || w.kind || 'Workspace') + (selected ? ' ✓' : ''),
          { sessionId: session.sessionId, accountId: w.accountId });
      }
    }
    return { title, state: options, components: [
      rows.length ? { type: 'table', columns: ['Login', 'Status', 'Workspaces'], rows } : text('Accounts', 'No saved login'),
      ...(options.size ? [select('target', 'Workspace', [...options.keys()])] : []),
    ], actions: [
      ...(options.size ? [action('switch', 'Switch', 'Change the login or workspace for this App Server and its other sessions?')] : []),
      ...(canAdd ? [action('add', 'Add login', 'Start a browser sign-in on this host?')] : []), reload,
    ] };
  };
  return panel('accounts', title, list, async ({ action: id, state, values }) => {
    if (id === 'refresh') { await refresh(); return list(); }
    if (!idle()) return done('Wait for this session to become idle.');
    if (id === 'cancel') {
      const { status } = await api.call('account/login/cancel', { loginId: state.loginId });
      return done('Login · ' + status);
    }
    const reply = id === 'add' ? await api.call('accountSession/add', { switchToAddedAccount: false })
      : await api.call('accountSession/switch', { ...state.get(values.target), allowBrowserLogin: true });
    const url = reply.authUrl ?? reply.auth_url;
    if (url) return { title, state: { loginId: reply.loginId ?? reply.login_id },
      components: [text('Sign in, then refresh to check the account', url)],
      actions: [reload, action('cancel', 'Cancel sign-in')] };
    await refresh();
    return list();
  });
}

export function features(api) {
  const title = 'App Server features';
  const list = async cursor => {
    const { data, nextCursor } = await api.call('experimentalFeature/list', { threadId: api.threadId, cursor });
    const entries = new Map(data.filter(f => f.stage !== 'removed').map(f => [
      (f.enabled ? 'On' : 'Off') + ' · ' + f.name + ' · ' + f.stage, f,
    ]));
    return { title, state: { entries, nextCursor }, components: [
      text('Scope', 'Runtime change for every session on this server.'),
      ...(entries.size ? [select('feature', 'Feature', [...entries.keys()])] : [text('Features', 'None')]),
    ], actions: [...(entries.size ? [action('view', 'Details')] : []), ...(nextCursor ? [action('next', 'Next page')] : [])] };
  };
  return panel('features', title, () => list(), async ({ action: id, state, values }) => {
    if (id === 'next') return list(state.nextCursor);
    if (id === 'view') {
      const f = state.entries.get(values.feature);
      return { title: f.displayName || f.name, state: f, components: [
        text(f.name, f.description || f.announcement || f.stage),
        text('Default', f.defaultEnabled ? 'On' : 'Off'),
      ], actions: [action('toggle', f.enabled ? 'Disable' : 'Enable', 'Apply this change to the entire App Server?')] };
    }
    const { enablement } = await api.call('experimentalFeature/enablement/set', { enablement: { [state.name]: !state.enabled } });
    return done(enablement[state.name] === !state.enabled ? state.name + (state.enabled ? ' disabled.' : ' enabled.')
      : 'This server did not apply the requested state.');
  });
}

async function write(api, keyPath, value) {
  const { status } = await api.call('config/value/write', { keyPath, value, mergeStrategy: 'replace' });
  return done(status === 'ok' ? 'Saved to the host configuration. Reopen affected sessions to reload.'
    : 'Saved, but a higher priority configuration overrides the change.');
}

export function hooks(api) {
  const title = 'Configured hooks';
  const read = () => api.call('hooks/list', { threadId: api.threadId });
  return panel('hooks', title, async () => {
    const { data } = await read();
    const entries = new Map();
    const components = [];
    for (const group of data) {
      for (const h of group.hooks) entries.set((entries.size + 1) + ' · ' + h.eventName + ' · ' +
        (h.enabled ? h.trustStatus : 'Off') + ' · ' + h.sourcePath, h);
      for (const e of [...group.errors, ...group.warnings]) components.push(text(group.cwd, e.message ?? String(e)));
    }
    if (!entries.size) return { title, components: [...components, text('Hooks', 'None')] };
    return { title, state: entries, components: [select('hook', 'Hook', [...entries.keys()]), ...components],
      actions: [action('inspect', 'Inspect hook')] };
  }, async ({ action: id, state, values }) => {
    if (id === 'inspect') {
      const h = state.get(values.hook);
      return { title: h.eventName, state: h, components: [
        text('Source', h.sourcePath), text('Matcher', h.matcher || 'All'),
        text(h.handlerType, h.command ?? h.tool ?? h.trustStatus), text('Trust', h.trustStatus),
        ...(h.currentHash ? [text('Version hash', h.currentHash)] : []),
      ], actions: h.isManaged ? [] : [
        action('toggle', h.enabled ? 'Disable' : 'Enable', 'Change this hook in your host configuration?'),
        ...(h.currentHash && h.trustStatus !== 'trusted' && h.handlerType === 'command' ?
          [action('trust', 'Trust this version', 'Allow this exact command hook to execute on this host?')] : []),
      ] };
    }
    const { data } = await read();
    const h = data.flatMap(group => group.hooks).find(v => v.key === state.key);
    if (!h || h.isManaged || h.currentHash !== state.currentHash || h.enabled !== state.enabled)
      return done('Hook changed. Inspect it again.');
    const path = 'hooks.state.' + JSON.stringify(h.key);
    return id === 'toggle' ? write(api, path + '.enabled', !h.enabled) : write(api, path + '.trusted_hash', h.currentHash);
  });
}

export function apps(api) {
  const title = 'Applications';
  const list = async cursor => {
    const { data, nextCursor } = await api.call('app/list', { threadId: api.threadId, cursor });
    const entries = new Map(data.map((a,i) => [(i + 1) + ' · ' + a.name + (a.isEnabled ? ' · On' : ' · Off'), a]));
    return { title, state: { entries, nextCursor }, components: [
      entries.size ? select('app', 'Application', [...entries.keys()]) : text('Apps','None'),
    ], actions: [...(entries.size ? [action('view','Details and tools')] : []),
      ...(nextCursor ? [action('next', 'Next page')] : [])] };
  };
  return panel('apps', title, () => list(), async ({ action: id, state, values }) => {
    if (id === 'next') return list(state.nextCursor);
    if (id === 'toggle') return write(api, 'apps.' + JSON.stringify(state.id) + '.enabled', !state.isEnabled);
    const app = state.entries.get(values.app);
    const { apps } = await api.call('app/read', { appIds: [app.id], threadId: api.threadId, includeTools: true });
    const details = apps.find(a => a.id === app.id) ?? app;
    return { title: app.name, state: app, components: [
      text('Access', app.isAccessible ? 'Connected' : 'Not connected'),
      ...(details.description ? [text('Description', details.description)] : []),
      ...(details.installUrl ? [text('Connect', details.installUrl)] : []),
      ...(details.toolSummaries ?? []).map(t => text(t.name, t.disabledReason || t.description || t.title || '')),
    ], actions: [action('toggle', app.isEnabled ? 'Disable' : 'Enable', 'Change this app in your host configuration?')] };
  });
}
