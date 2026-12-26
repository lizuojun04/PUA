import { choice, field, form, jsonField, secret } from './form.js';
import { grouped, items, option } from './ui.js';

export async function apiKeys(app, backend, formType) {
  const { ui } = app;
  const { active, keys } = await app.call('api-keys', { backend });
  const endpoint = formType === 'endpoint';
  return ui.menu(
    'API keys · ' + backend,
    grouped(
      [option('+ Save API key', 'new'), ...(!endpoint ? [option('Official sign-in', null, active ? '' : '✓')] : [])],
      keys.map(k => option(k.name, k, [active === k.id ? '✓' : '', k.model].filter(Boolean).join(' '))),
    ),
    async (row) => {
      if (row === 'new') {
        await form(ui, {
          title: 'Save API key · ' + backend + ' · ' + app.host,
          fields: [
            field('name', 'Name'),
            field('baseUrl', 'Base URL'),
            field('model', endpoint ? 'Model IDs' : 'Default model', endpoint ? 'Comma-separated' : 'Optional'),
            secret('key', 'API key', 'Required'),
          ],
          submit: ({ name, baseUrl, model = '', key }) =>
            app.call('api-key-save', { backend, name, baseUrl, model, key }),
        });
      } else {
        const use = () => app.call('api-key-use', { backend, keyId: row?.id ?? null });
        const remove = async () => {
          await ui.confirm('Remove ' + row.name + '?');
          await app.call('api-key-remove', { backend, keyId: row.id });
        };
        if (!row) await use();
        else if (endpoint) await remove();
        else
          await ui.menu(row.name, items({ use: 'Use for new chats', remove: 'Remove' }), (action) =>
            action === 'remove' ? remove() : use(),
          );
      }
      await app.refresh();
    },
  );
}

export async function mcpForm(app, row) {
  const revision = row?.revision;
  const existing = row
    ? (await app.call('runtime', { runtime: { action: 'mcp-settings', name: row.name, revision } })).settings
    : {};
  const { transport = 'stdio', command = '', url = '', args = [], env, headers, ...other } = existing;
  const values = {
    name: row?.name || '',
    transport,
    command,
    url,
    args: JSON.stringify(args),
    other: JSON.stringify(other),
  };
  return form(app.ui, {
    title: (row ? 'Edit MCP · ' + row.name : 'Add MCP server') + ' · ' + app.host,
    values,
    fields: (v) => [
      ...(!row ? [field('name', 'Server name')] : []),
      choice('transport', 'Transport', { stdio: 'Command', 'streamable-http': 'HTTP' }, true),
      ...(v.transport === 'stdio'
        ? [
            field('command', 'Executable'),
            field('args', 'Arguments · JSON'),
            secret('env', 'Environment · JSON', env ? 'Empty keeps saved values' : 'Optional'),
          ]
        : [
            field('url', 'Server URL'),
            secret('headers', 'Headers · JSON', headers ? 'Empty keeps saved values' : 'Optional'),
          ]),
      field('other', 'Other options · JSON'),
    ],
    async submit(v) {
      const settings = { ...jsonField(v.other, 'Other options'), transport: v.transport };
      if (v.transport === 'stdio')
        Object.assign(settings, {
          command: v.command,
          args: jsonField(v.args || '[]', 'Arguments'),
          env: v.env ? jsonField(v.env, 'Environment') : env,
        });
      else Object.assign(settings, { url: v.url, headers: v.headers ? jsonField(v.headers, 'Headers') : headers });
      const name = v.name.trim();
      await app.call('runtime', { runtime: { action: 'mcp', name, revision, settings } });
      return name;
    },
  });
}

export async function importMcp(app) {
  const { ui } = app;
  const { found } = await app.call('runtime', { runtime: { action: 'mcp-import' } });
  return ui.menu(
    'Import from CLI',
    found.map((r) => option(r.name || r.file, r, r.agent + ' · ' + r.status)),
    async (row) => {
      if (row.status !== 'ready') return ui.view(row.status, row.file);
      await ui.confirm('Move ' + row.name + ' to PUA?', 'The original entry will be removed from ' + row.file);
      const { name } = await app.call('runtime', { runtime: { action: 'mcp-import', pick: row.id } });
      ui.notice('Imported · ' + name);
    },
  );
}

export async function mcpService(app, { name, revision }) {
  const { ui } = app;
  const request = (extra) => app.call('runtime', { runtime: { action: 'mcp-service', name, revision, ...extra } });
  const current = await request();
  return ui.menu(
    name,
    items({
      configure: 'Configure automatic startup',
      ...(current.enabled ? { stop: 'Disable automatic startup' } : {}),
    }),
    async (action) => {
      if (action === 'configure') {
        await form(ui, {
          title: 'Automatic startup · ' + name + ' · ' + app.host,
          save: 'Enable and start',
          values: { command: current.command || '', cwd: current.cwd || '', args: JSON.stringify(current.args || []) },
          fields: [
            field('command', 'Executable'),
            field('cwd', 'Working directory', '', { complete: true }),
            field('args', 'Arguments · JSON'),
            secret('env', 'Environment · JSON', 'Empty keeps saved values'),
          ],
          submit: (v) =>
            request({
              launch: {
                command: v.command,
                cwd: v.cwd,
                args: jsonField(v.args, 'Arguments'),
                env: v.env ? jsonField(v.env, 'Environment') : current.env,
              },
            }),
        });
      } else {
        await ui.confirm('Disable ' + name + ' on ' + app.host + '?');
        await request({ launch: null });
      }
      ui.notice('Saved · ' + name);
    },
    current.online ? 'Listening' : 'Offline',
  );
}
