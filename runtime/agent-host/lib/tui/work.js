import { option, items } from './ui.js';
import { sessionRows, pickWorkspace } from './sessions.js';
import { exec, launcher, read, save, names, forget } from './config.js';

export const cli = (...args) =>
  exec(process.execPath, [launcher, ...args], { maxBuffer: 8 * 1024 * 1024 }).then((r) => r.stdout.trimEnd());

export async function hosts(app, manage, arg) {
  const { ui } = app;
  const options = (await cli('host', 'list'))
    .split('\n')
    .filter(Boolean)
    .map((s) => option(s.trim(), s.replace(/^✓/, '').trim()));
  const alias =
    arg || (await ui.choose('Hosts', [option('This computer', ''), ...options, option('+ Add SSH alias', ':add')]));
  if (alias === ':add') {
    const name = await ui.prompt('OpenSSH host · ~/.ssh/config');
    await ui.confirm('Install or reuse PUA on ' + name + '?');
    await cli('host', 'add', name);
    return hosts(app, false, name);
  }
  if (manage && alias) {
    const op = await ui.choose(
      alias,
      items({ use: 'Connect', link: 'Enable cross-host Hive link', remove: 'Remove saved alias' }),
    );
    if (op !== 'use') {
      await ui.confirm(op + ' · ' + alias + '?');
      const result = await cli('host', op, alias, ...(op === 'link' ? ['--background'] : []));
      return ui.notice(result || 'Saved');
    }
  }
  await app.selectHost(alias);
  app.home();
}

export async function dashboard(app) {
  const { ui } = app;
  const saved = (await cli('host', 'list'))
    .split('\n')
    .filter((s) => s.startsWith('✓'))
    .map((s) => s.slice(1).trim());
  const aliases = [...new Set(['', ...app.links.keys(), ...saved])];
  const rows = await Promise.all(
    aliases.map(async (host) => {
      const name = host || 'Local';
      try {
        const link = await app.connection(host);
        const [{ live }, { value: jobs }] = await Promise.all([
          link.call({ op: 'list', mode: 'fast' }),
          link.call({ op: 'job', action: 'list' }),
        ]);
        return [
          option(name, { host }, live.length + ' sessions · ' + jobs.length + ' jobs'),
          ...sessionRows(live).map((r) => option(name + ' · ' + r.label, { host, s: r.value }, r.detail)),
          ...jobs.map((j) => option(name + ' · ' + j.name, { host, job: j.id }, j.state)),
        ];
      } catch (e) {
        return [option(name, { host }, e.message)];
      }
    }),
  );
  const { host, s, job } = await ui.choose('Dashboard · sessions and jobs', rows.flat());
  if (app.link.alias !== host) {
    await app.selectHost(host);
    app.home();
  }
  if (s) return app.open(s);
  if (job) return jobs(app, job);
}
export async function jobs(app, id) {
  const { ui } = app;
  const request = (action, args) => app.call('job', { action, ...args }).then((r) => r.value);
  const all = await request('list');
  const j = id
    ? all.find((r) => r.id === id)
    : await ui.choose('Background jobs · ' + app.host, [
        ...all.map((r) => option(r.name, r, [r.state, r.cwd, r.id].join(' · '))),
        option('+ Shell command', false),
        option('+ Slurm batch script', true),
      ]);
  if (j === undefined) throw Error('Unknown job');
  if (typeof j === 'boolean') {
    const cwd = await app.path(await ui.prompt('Working directory', app.cwd || '~', { complete: true }));
    const name = await ui.prompt('Job name');
    const cmd = await ui.prompt(j ? 'Slurm batch script path' : 'Shell command');
    await ui.confirm('Run on ' + app.host + ' · ' + cwd + '?', cmd);
    const job = await request('run', { name, cwd, slurm: j, argv: j ? [cmd] : ['sh', '-c', cmd] });
    return ui.notice('Started · ' + job.id);
  }
  const action = id
    ? 'logs'
    : await ui.choose(
        j.name,
        items({ logs: 'Logs', info: 'Details', ...(j.state === 'running' ? { stop: 'Stop job' } : {}) }),
      );
  if (action === 'info') return ui.view(j.name, j, 'code:json');
  if (action === 'stop') {
    await ui.confirm('Stop ' + j.name + ' · ' + app.host + '?');
    await request('stop', { id: j.id });
    return;
  }
  await ui.view(j.name, (await request('logs', { id: j.id })).text, 'code:txt');
}
export async function hive(app) {
  const { ui } = app;
  const { rooms, agents } = await app.call('room-list');
  const r = await ui.choose('Hive · ' + app.host, [
    option('+ New task', null),
    ...rooms.map((r) => option(r.title || r.id, r, r.members.join(', '))),
  ]);
  if (!r) {
    const rows = agents.map((a) => option(a.label || a.id, a.id, a.id));
    const lead = await ui.choose('Lead for this task', rows);
    const selected = new Set([lead]);
    for (;;) {
      const id = await ui.choose('Collaborators', [
        option('Continue', null),
        ...rows
          .filter((o) => o.value !== lead)
          .map((o) => option((selected.has(o.value) ? '✓ ' : '') + o.label, o.value, o.detail)),
      ]);
      if (!id) break;
      if (selected.has(id)) selected.delete(id);
      else selected.add(id);
    }
    const cwd = app.cwd || (await pickWorkspace(app));
    const text = await ui.prompt('Task for ' + lead);
    await ui.confirm('Start task · ' + cwd + '?', text + '\n' + [...selected].join(' · '));
    const { room } = await app.call('room-open', { cwd, text, agents: [...selected], first: [lead] });
    return ui.notice('Started · ' + room);
  }
  const room = r.id;
  const action = await ui.choose(
    r.title || r.id,
    items({ read: 'Messages', board: 'Task board', say: 'Send message', add: 'Add task', stop: 'Stop' }),
  );
  if (action === 'read') {
    const { messages } = await app.call('room-read', { room });
    return ui.view(r.title || room, messages.map((m) => '### ' + m.by + '\n' + m.say).join('\n\n'));
  }
  if (action === 'board') return ui.view('Tasks', r.tasks, 'code:json');
  if (action === 'say') return app.call('room-say', { room, text: await ui.prompt('Message') });
  if (action === 'add') return app.call('room-add', { room, title: await ui.prompt('Task') });
  await ui.confirm('Stop task ' + room + '?');
  await app.call('room-stop', { room });
}
export async function profiles(app, arg) {
  const { ui } = app;
  const name =
    arg ||
    (await ui.choose('Profiles', [
      option('+ Save current settings', ''),
      ...names('profile-').map((n) => option(n.slice(8), n.slice(8))),
    ]));
  if (!name) {
    const label = await ui.prompt('Profile name');
    if (!label) throw Error('Enter a profile name');
    if (read('profile-' + label, null)) await ui.confirm('Replace ' + label + '?');
    const { models, modes, effort } = app.caps;
    save('profile-' + label, {
      host: app.link.alias,
      agent: app.agent,
      cwd: app.cwd,
      model: models?.current,
      mode: modes?.current,
      effort: effort?.current,
      channel: app.current?.activeChannel?.id ?? null,
    });
    return ui.notice('Saved · pua --profile ' + label);
  }
  if (!arg && (await ui.choose(name, [option('Open', false), option('Delete', true)]))) {
    await ui.confirm('Delete profile ' + name + '?');
    return forget('profile-' + name);
  }
  return app.init({ profile: name });
}
