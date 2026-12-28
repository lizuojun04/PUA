import { cancel, grouped, option } from './ui.js';
import { field, form, jsonField, secret } from './form.js';
import { mcpForm } from './provider-tools.js';

const request = (app, action, args) => app.call('runtime', {runtime: {action, ...args}});
const agent = (app, id) => app.agents.find(a => a.id === id)?.label ?? id;

async function migrate(app, row) {
  const { ui, cwd } = app;
  if (row.status !== 'ready') {
    const detail = [row.file, row.target, row.project, row.reason].filter(Boolean).join('\n');
    const status = {
      conflict: 'The name is already in use. The original entry was not changed.',
      unreadable: 'Check file permissions and syntax.',
      unsupported: 'This configuration cannot be moved safely. Manage it in the source CLI.',
    };
    await ui.view(row.status, [detail, status[row.status]].join('\n\n'), 'text');
    throw cancel;
  }
  const grant = row.sharedWith
    ? await ui.choose('Grant access to one agent', [row.agent,...row.sharedWith].map(id => option(agent(app,id),id)),
      'Moving this shared file entry removes it for all readers.')
    : row.agent;
  const detailTable = [['Field', 'Value'], ['Source file', row.file]];
  if (row.target) detailTable.push([row.transport === 'streamable-http' ? 'Server host' : 'Program', row.target]);
  if (row.project) detailTable.push(['Source project', row.project]);
  if (row.merge) detailTable.push(['Merge into', row.merge]);
  detailTable.push(['Grant access to', agent(app, grant)], ['Scope', 'All workspaces on this host']);
  await ui.confirm('Move ' + row.name + ' to PUA?', [
    'Back up the source file and remove only this entry.',
    row.merge && 'Keep existing grants.',
    'Reopen affected sessions.',
  ].filter(Boolean).join('\n'), { detailTable });
  ui.busy('Importing ' + row.name);
  const { name } = await request(app, 'mcp-import', { pick: row.id, grant, cwd });
  ui.notice('Imported · ' + name + ' · Reopen affected sessions');
  return name;
}

export async function mcpServers(app, access) {
  const { ui } = app;
  const title = 'Servers and agent access';
  const cursor = {};
  for (;;) {
    const [managed, scan] = await Promise.allSettled([
      app.call('mcp-access'),
      request(app, 'mcp-import', {cwd: app.cwd}),
    ]);
    const rows = (managed.value?.servers ?? []).map(s =>
      option(s.name, s.name, ['PUA', ...s.agents.map(id => agent(app,id))].join(' · ')));
    const {found = [], sources = []} = scan.value ?? {};
    const native = found.map(r => option(r.name || r.file, r,
      ['Native', [r.agent, ...r.sharedWith ?? []].map(id => agent(app,id)).join(' / '), r.reason || r.status].join(' · ')));
    const info = [
      managed.status === 'rejected' && 'Could not read PUA servers',
      scan.status === 'rejected' ? 'CLI scan failed' : !found.length && !rows.length && 'No native MCP servers found',
    ].filter(Boolean).join(' · ');
    const actions = [option('Rescan', ':rescan')];
    if (sources.length) actions.unshift(option('Scan details', ':files', sources.length + ' files'));
    const result = await ui.menu(title, grouped(rows, native, actions), async choice => {
      if (choice === ':rescan') return choice;
      if (choice === ':files') {
        const rows = sources.map(({agent: id, status, count, file}) => [
          agent(app, id), status, status === 'found' || status === 'empty' ? String(count) : '—', file,
        ]);
        await ui.ask({
          title: 'Scanned files',
          view: {kind: 'tables', tables: [[['Agent', 'Status', 'Count', 'Configuration file'], ...rows]]},
        });
        throw cancel;
      }
      if (typeof choice === 'string') return access(choice);
      try { return await migrate(app, choice); }
      catch (error) {
        if (error === cancel) throw error;
        await ui.view('Import failed', error.message + '\nRescan before trying again.', 'text');
        return ':rescan';
      }
    }, info, cursor);
    if (result !== ':rescan') return result;
  }
}

async function install(app, entry) {
  const {ui} = app;
  return ui.menu(entry.title, entry.variants.map(v =>
    option(v.kind + ' · ' + v.label, v, v.supported ? '' : 'Unsupported')), async variant => {
    const {kind, spec, fields, label} = variant;
    let supported = variant.supported;
    if (supported && kind === 'npm') {
      ui.busy('Checking package compatibility');
      try {
        const {identifier, version} = spec;
        supported = (await request(app, 'mcp-npm-support', {identifier, version})).supported;
      } catch {
        await ui.view('Package check failed', 'Check the host network and select this package to retry.', 'text');
        throw cancel;
      }
    }
    if (!supported) {
      await ui.view('Unavailable on this host', label, 'text');
      throw cancel;
    }
    const {servers} = await app.call('mcp-access');
    const stem = entry.id.split('/').at(-1).replace(/[^\w-]/g, '-') || 'mcp';
    let name = stem.slice(0,32);
    for (let i = 2; servers.some(r => r.name === name); ++i) {
      const suffix = '-' + i;
      name = stem.slice(0,32 - suffix.length) + suffix;
    }
    return form(ui, {
      title: 'Add · ' + label, values: {name},
      fields: [field('name','Server name'), ...Object.entries(fields).map(([key, f]) =>
        (f.isSecret ? secret : field)('param:' + key, key + (f.isRequired ? ' *' : ''), f.placeholder || f.description))],
      async submit(input) {
        const values = Object.create(null);
        for (const [key, f] of Object.entries(fields)) {
          const value = input['param:' + key] || '';
          if (f.isRequired && !value.trim()) throw Error('Required · ' + key);
          if (value) values[key] = value;
        }
        await ui.confirm('Add third-party MCP?', [entry.id, label,
          kind === 'streamable-http' ? 'Only connect to a trusted service.' : 'Only run packages you trust on this host.',
          'Choose agent access after adding.'].join('\n'));
        const name = input.name.trim();
        ui.busy('Adding ' + name);
        await request(app, 'mcp', {name, variant: {kind,spec}, values});
        return name;
      },
    });
  }, entry.description);
}

async function directory(app) {
  const {ui} = app;
  const pages = [{registry: null, npm: null}];
  let search = '';
  for (;;) {
    const sources = Object.entries(pages.at(-1));
    ui.busy('Searching MCP directory');
    const results = await Promise.allSettled(sources.map(([source, cursor]) =>
      request(app, 'mcp-directory', {source, cursor, search})));
    const next = {}, failed = [], entries = [], seen = new Set();
    results.forEach(({value}, i) => {
      const [source] = sources[i];
      if (!value) { failed.push(source); return; }
      if (value.next) next[source] = value.next;
      for (const item of value.entries) {
        if (source === 'npm' && seen.has(item.variants[0].label)) continue;
        for (const v of item.variants) if (v.kind === 'npm' && v.supported) seen.add(v.label);
        const kinds = [...new Set(item.variants.filter(v => v.supported).map(v => v.kind))];
        entries.push(option(item.id, item, source + ' · ' + (kinds.join(' / ') || 'Unsupported')));
      }
    });
    const navigation = [option('Search', ':search', search), option('Refresh', ':refresh')];
    if (pages.length > 1) navigation.push(option('Previous page', ':back'));
    if (Object.keys(next).length) navigation.push(option('Next page', ':next'));
    const detail = [!entries.length && 'No results', failed.length && 'Unavailable · ' + failed.join(', ')].filter(Boolean);
    const result = await ui.menu('Online directory · ' + pages.length, grouped(navigation, entries), async choice => {
      if (choice === ':search') {
        search = await ui.prompt('Search MCP Registry and npm', search);
        pages.splice(1);
      } else if (choice === ':back') pages.pop();
      else if (choice === ':next') pages.push(next);
      else if (choice !== ':refresh') {
        if (!choice.variants.length) {
          await ui.view('No supported transport', choice.description, 'text');
          throw cancel;
        }
        return install(app, choice);
      }
    }, detail.join(' · '));
    if (result) return result;
  }
}

export function addMcp(app) {
  return app.ui.menu('Add MCP server', grouped([
    option('Online directory', 'directory', 'MCP Registry · npm'),
  ], [
    option('Command', 'stdio'), option('HTTP', 'streamable-http'), option('Paste JSON', 'json'),
  ]), async action => {
    if (action === 'directory') return directory(app);
    if (action === 'json') {
      const initial = await form(app.ui, {
        title: 'Paste one MCP server · JSON',
        fields: [secret('json', 'JSON', '{"mcpServers": {"name": {"command": "…"}}}')],
        save: 'Review',
        submit: input => request(app, 'mcp-json', {data: jsonField(input.json, 'MCP')}),
      });
      return mcpForm(app, undefined, initial);
    }
    return mcpForm(app, undefined, {settings: {transport: action}});
  });
}
