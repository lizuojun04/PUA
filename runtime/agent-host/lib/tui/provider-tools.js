import { items, option } from './ui.js';

export async function apiKeys(app, backend) {
  const { ui } = app;
  const { active, keys } = await app.call('api-keys', { backend });
  const pi = backend === 'acp:pi';
  const choice = await ui.choose('API keys · ' + backend, [
    option('+ Save API key', 'new'),
    ...(!pi ? [option('Official sign-in', null, active ? '' : '✓')] : []),
    ...keys.map((k) => option(k.name, k, [active === k.id ? '✓' : '', k.model].filter(Boolean).join(' '))),
  ]);
  if (choice === 'new') {
    const name = await ui.prompt('Name');
    const baseUrl = await ui.prompt('Base URL');
    const model = await ui.prompt(pi ? 'Model IDs · comma-separated' : 'Default model · optional');
    const key = await ui.prompt('API key', '', { secret: true });
    await ui.confirm('Save key on ' + app.host + '?', name);
    await app.call('api-key-save', { backend, name, baseUrl, model, key });
  } else if (
    choice &&
    (pi || (await ui.choose(choice.name, [option('Use for new chats', false), option('Remove', true)])))
  ) {
    await ui.confirm('Remove ' + choice.name + '?');
    await app.call('api-key-remove', { backend, keyId: choice.id });
  } else await app.call('api-key-use', { backend, keyId: choice?.id ?? null });
  await app.refresh();
}

export async function importMcp(app) {
  const { ui } = app;
  const { found } = await app.call('runtime', { runtime: { action: 'mcp-import' } });
  const row = await ui.choose(
    'Import from CLI',
    found.map((r) => option(r.name || r.file, r, r.agent + ' · ' + r.status)),
  );
  if (row.status !== 'ready') return ui.view(row.status, row.file);
  await ui.confirm('Move ' + row.name + ' to PUA?', 'The original entry will be removed from ' + row.file);
  const { name } = await app.call('runtime', { runtime: { action: 'mcp-import', pick: row.id } });
  ui.notice('Imported · ' + name);
}

export async function mcpService(app, { name, revision }) {
  const { ui } = app;
  const request = (extra) => app.call('runtime', { runtime: { action: 'mcp-service', name, revision, ...extra } });
  const current = await request();
  const action = await ui.choose(
    name,
    items({
      configure: 'Configure automatic startup',
      ...(current.enabled ? { stop: 'Disable automatic startup' } : {}),
    }),
    current.online ? 'Listening' : 'Offline',
  );
  let launch = null;
  if (action === 'configure') {
    const command = await ui.prompt('Executable', current.command);
    const cwd = await ui.prompt('Working directory', current.cwd, { complete: true });
    const args = JSON.parse(await ui.prompt('Arguments as JSON', JSON.stringify(current.args)));
    const env = await ui.prompt('Environment as JSON · blank to keep', '', { secret: true });
    launch = { command, cwd, args, env: env ? JSON.parse(env) : current.env };
  }
  await ui.confirm((launch ? 'Start ' + launch.command : 'Disable ' + name) + ' on ' + app.host + '?');
  await request({ launch });
  ui.notice('Saved · ' + name);
}
