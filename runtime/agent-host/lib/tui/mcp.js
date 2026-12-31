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
  const grant = row.agent;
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

const policies = [
  ['off', 'Off', 'Only users can change access'],
  ['ask', 'Ask', 'Confirm each agent request'],
  ['allow', 'Allow', 'Agents can grant or revoke without confirmation'],
];

async function changePolicy(app, current) {
  const mode = await app.ui.choose('Agent grant policy', policies.map(([id, label, hint]) =>
    option((current === id ? '✓ ' : '  ') + label, id, hint)),
  'Applies to mcp_grant and mcp_revoke across all workspaces on this Host.');
  if (current === mode) return;
  if (mode === 'allow') await app.ui.confirm('Allow automatic access changes?',
    'Any agent on this Host can grant itself or others access to existing MCP servers, including private ones, or revoke access without confirmation.');
  await app.call('mcp-policy-set', { mode });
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
      ['Native', agent(app, r.agent), r.reason || r.status].join(' · ')));
    const info = [
      managed.status === 'rejected' && 'Could not read PUA servers',
      scan.status === 'rejected' ? 'CLI scan failed' : !found.length && !rows.length && 'No native MCP servers found',
    ].filter(Boolean).join(' · ');
    const actions = [option('Rescan', ':rescan')];
    const { agentPolicy, reloads = [] } = managed.value ?? {};
    const controls = agentPolicy ? [
      option('Agent grant policy', ':policy', policies.find(([id]) => id === agentPolicy)[1]),
      ...reloads.map(session => option('↻ Reload · ' + session.title, session,
        agent(app, session.backendId) + (session.idle ? ' · Native tools' : ' · Busy'))),
    ] : [];
    if (sources.length) actions.unshift(option('Scan details', ':files', sources.length + ' files'));
    const result = await ui.menu(title, grouped(rows, controls, native, actions), async choice => {
      if (choice === ':rescan') return choice;
      if (choice === ':policy') {
        await changePolicy(app, agentPolicy);
        return ':rescan';
      }
      if (reloads.includes(choice)) {
        if (!choice.idle) {
          ui.notice('Finish pending work first. Access through pua_mcp is already updated.');
          return ':rescan';
        }
        await ui.confirm('Reload native MCP tools?', choice.title +
          '\nReconnect this conversation for all clients. History is preserved. Access through pua_mcp is already updated.');
        await app.call('mcp-reload', { key: choice.key, instanceId: choice.instanceId });
        ui.notice('Native tools reloaded');
        return ':rescan';
      }
      if (choice === ':files') {
        const table = [['Agent', 'Status', 'Count', 'Configuration file']];
        for (const [id, files] of Map.groupBy(sources, source => source.agent)) {
          for (const [index, {status, count, file}] of files.entries()) {
            const total = status === 'found' || status === 'empty' ? String(count) : '—';
            table.push([index === 0 ? agent(app, id) : '', status, total, file]);
          }
        }
        await ui.ask({title: 'Scanned files', view: {kind: 'tables', tables: [table]}});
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

function searchResults(query, sources) {
  return {
    query, sources, next: new Map(sources.map(s => [s.id, null])), seen: new Set(),
    entries: new Map(), packages: new Map(), failed: [], loading: false,
  };
}

function mergePage(results, source, page) {
  const info = results.sources.find(s => s.id === source);
  if (page.next && !results.seen.has(source + ':' + page.next)) results.next.set(source, page.next);
  for (const item of page.entries) {
    const value = source + ':' + item.id;
    if (results.entries.has(value)) continue;
    const supported = item.variants.filter(v => v.supported);
    if (!info.packageKind) {
      for (const v of supported) {
        const match = results.sources.find(s => s.packageKind === v.kind);
        if (!match || !v.spec.identifier) continue;
        const pkg = match.id + ':' + v.spec.identifier;
        if (!results.packages.has(pkg)) results.packages.set(pkg, value);
      }
    }
    const kinds = [...new Set(supported.map(v => v.kind))].join(' / ');
    const detail = info.packageKind && kinds ? info.name : info.name + ' · ' + (kinds || 'Unsupported');
    results.entries.set(value, {item, detail});
  }
}

function directoryItem({entries, packages}, value) {
  const key = packages.get(value) ?? value;
  const {item} = entries.get(key);
  const variants = [...item.variants];
  for (const [pkg, server] of packages) {
    if (server !== key || !entries.has(pkg)) continue;
    const [release] = entries.get(pkg).item.variants;
    if (!variants.some(v => v.kind === release.kind && v.label === release.label)) variants.push(release);
  }
  return {...item, variants};
}

function directoryView({query, sources, entries, packages, next, failed, loading}, selected) {
  const rows = [], shown = new Set();
  for (const value of entries.keys()) {
    const key = packages.get(value) ?? value;
    if (shown.has(key)) continue;
    shown.add(key);
    const {item, detail} = entries.get(key);
    rows.push({label: item.id, value, detail, group: 1});
  }
  const detail = [
    !loading && !rows.length && failed.length < sources.length && 'No results',
    failed.length && 'Unavailable · ' + failed.join(', '),
  ].filter(Boolean).join(' · ');
  if (rows.length || !loading) rows.unshift(option('Refresh', ':refresh'));
  const index = rows.findIndex(r => r.value === selected);
  return {query, rows, detail, loading, more: next.size > 0, selected: index < 0 ? Number(rows.length > 1) : index};
}

async function directory(app) {
  const {ui} = app;
  const {sources: available} = await request(app, 'mcp-directory-sources');
  if (!available.length) return ui.notice('Online directory unavailable');
  let results = searchResults('', available), selected, menu, timer;
  async function load() {
    const batch = results;
    if (batch.loading || !batch.next.size) return;
    batch.loading = true;
    const current = () => results === batch && ui.active === menu;
    const redraw = () => {
      if (current()) ui.send({update: menu.id, search: directoryView(batch)});
    };
    const initial = directoryView(batch).rows.length;
    do {
      const sources = [...batch.next];
      batch.next.clear();
      let pending = sources.length;
      await Promise.all(sources.map(async ([source, cursor]) => {
        batch.seen.add(source + ':' + cursor);
        try {
          const page = await request(app, 'mcp-directory', {source, cursor, search: batch.query});
          mergePage(batch, source, page);
        } catch {
          batch.failed.push(available.find(s => s.id === source).name);
        }
        if (--pending) redraw();
      }));
    } while (current() && batch.next.size && directoryView(batch).rows.length <= initial);
    batch.loading = false;
    redraw();
  }
  function search({query, more}) {
    if (more) {
      if (results.query === query) void load();
      return;
    }
    clearTimeout(timer);
    results = searchResults(query, available);
    if (query) timer = setTimeout(load, 400);
    else void load();
  }
  for (;;) {
    const first = !results.seen.size;
    const display = first ? {rows: [], loading: true} : directoryView(results, selected);
    const choice = ui.ask({
      title: 'Online directory', remoteSearch: true, value: results.query, ...display,
    });
    menu = ui.active;
    menu.onSearch = search;
    if (first) void load();
    try { ({value: selected} = await choice); }
    finally { clearTimeout(timer); }
    if (selected === ':refresh') {
      results = searchResults(results.query, available);
      continue;
    }
    const item = directoryItem(results, selected);
    try {
      if (!item.variants.length) await ui.view('No supported transport', item.description, 'text');
      else return await install(app, item);
    } catch (error) {
      if (error !== cancel) throw error;
    }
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
