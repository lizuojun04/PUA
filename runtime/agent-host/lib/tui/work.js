import { form, field } from './form.js';
import { option, items } from './ui.js';
import { sessionRows } from './sessions.js';
import { read, save, names, forget } from './config.js';

async function invite(ui, local) {
  await ui.confirm('Pair a trusted device?', 'Scanning grants access to this host and its agents.');
  const { link } = await local.call({ op: 'devices', action: 'invite' });
  const modal = ui.view('Scan in PUA · Esc cancels pairing', link, 'pairing');
  const { id } = ui.active;
  const check = async () => {
    try {
      const { inviting } = await local.call({ op: 'devices' });
      if (ui.active?.id !== id) return;
      if (inviting) timer = setTimeout(check, 1000);
      else ui.answer({ id });
    } catch (e) {
      if (ui.active?.id === id) ui.dismiss();
      ui.notice(e.message);
    }
  };
  let timer = setTimeout(check, 1000);
  try {
    await modal;
  } finally {
    clearTimeout(timer);
    if (!local.closed) await local.call({ op: 'devices', action: 'cancel' });
  }
}

export async function hosts(app, manage, arg) {
  const { ui } = app;
  const local = await app.connection('');
  const { hosts: known } = await local.call({ op: 'hosts', action: 'list' });
  const options = known.map((h) => option((h.saved ? '✓ ' : '') + h.alias, h.alias, h.linked ? 'Hive' : 'SSH'));
  const { devices } = await local.call({ op: 'devices' });
  for (const device of devices.filter((d) => d.dial))
    options.push(option(device.name, '@' + device.id, device.online ? 'Paired' : 'Offline'));
  options.push(option('Paired devices', ':devices'));
  const open = (alias) => hostOptions(app, local, known, devices, manage, alias);
  if (arg) return open(arg);
  return ui.menu('Hosts', [option('This computer', ''), ...options, option('+ Add SSH alias', ':add')], open);
}

async function hostOptions(app, local, known, devices, manage, alias) {
  const { ui } = app;
  if (alias === ':devices') {
    return ui.menu(
      'Paired devices',
      [
        option('Show pairing QR code', ':invite'),
        option('+ Pair with a computer', null),
        option('Rename this host', ':rename'),
        ...devices.map((d) => option(d.name, d, d.online ? 'Connected' : 'Offline')),
      ],
      async (device) => {
        if (!device) {
          const link = await ui.prompt('Paste the pairing link from your computer', '', { secret: true });
          await ui.confirm('Join this computer?', 'Only accept pairing links from a trusted host.');
          await local.call({ op: 'devices', action: 'join', link });
        } else if (device === ':invite') {
          await invite(ui, local);
        } else if (device === ':rename') {
          await local.call({ op: 'devices', action: 'rename', name: await ui.prompt('Name') });
        } else {
          return ui.menu(
            device.name,
            [...(device.dial ? [option('Connect', 'connect')] : []), option('Remove pairing', 'remove')],
            async (op) => {
              if (op === 'connect') return hosts(app, false, '@' + device.id);
              await ui.confirm('Remove ' + device.name + '?');
              await local.call({ op: 'devices', action: 'remove', device: device.id });
              return hosts(app, false);
            },
          );
        }
        return hosts(app, false);
      },
    );
  }
  if (alias === ':add') {
    const name = await ui.prompt('OpenSSH host · ~/.ssh/config');
    await ui.confirm('Install or reuse PUA on ' + name + '?');
    await local.call({ op: 'hosts', action: 'add', alias: name });
    return hosts(app, false, name);
  }
  if (manage && alias && !alias.startsWith('@')) {
    return ui.menu(
      alias,
      items({
        use: 'Connect',
        ...(known.find((h) => h.alias === alias)?.linked
          ? { unlink: 'Disconnect Hive' }
          : { link: 'Enable cross-host Hive link' }),
        remove: 'Remove saved alias',
      }),
      async (op) => {
        if (op === 'use') return connect();
        await ui.confirm(op + ' · ' + alias + '?');
        await local.call({ op: 'hosts', action: op, alias });
        return ui.notice('Saved');
      },
    );
  }
  return connect();
  async function connect() {
    await app.selectHost(alias);
    app.home();
  }
}

export async function changeHiveLink(ui, link, { alias, linked }) {
  await ui.confirm(
    (linked ? 'Disconnect ' : 'Link ') + alias + (linked ? ' from Hive?' : ' to Hive?'),
    linked
      ? 'This affects all attached devices.'
      : 'Only link a trusted host. PUA can install its service and exchange tasks and messages after this window closes.',
  );
  await link.call({ op: 'hosts', action: linked ? 'unlink' : 'link', alias });
}

export async function hiveLinks(app) {
  const { ui } = app;
  const cursor = {};
  for (;;) {
    const { hosts } = await app.call('hosts', { action: 'list' });
    await ui.menu(
      'Background Hive links · ' + app.host,
      hosts.map((h) => option(h.alias, h, h.linked ? 'Connected' : 'Connect')),
      (row) => changeHiveLink(ui, app.link, row),
      'SSH aliases on this host · ~/.ssh/config',
      cursor,
    );
  }
}

export async function dashboard(app) {
  const { ui } = app;
  const local = await app.connection('');
  const { hosts } = await local.call({ op: 'hosts', action: 'list' });
  const { devices } = await local.call({ op: 'devices' });
  const saved = [
    ...hosts.filter((h) => h.saved).map((h) => h.alias),
    ...devices.filter((d) => d.dial).map((d) => '@' + d.id),
  ];
  const aliases = [...new Set(['', ...app.links.keys(), ...saved])];
  const rows = await Promise.all(
    aliases.map(async (host) => {
      const name = host || 'Local';
      try {
        const link = await app.connection(host);
        const [{ live }, { value: jobs }] = await Promise.all([
          link.call({ op: 'list', mode: 'fast' }),
          link.call({ op: 'job', action: 'list' }).catch((e) => {
            if (e.code === 'unsupported') return { value: [] };
            throw e;
          }),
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
  return ui.menu('Dashboard · sessions and jobs', rows.flat(), async ({ host, s, job }) => {
    if (app.link.alias !== host) {
      await app.selectHost(host);
      app.home();
    }
    if (s) return app.open(s);
    if (job) return jobs(app, job);
  });
}
export async function jobs(app, id) {
  const { ui } = app;
  const request = (action, args) => app.call('job', { action, ...args }).then((r) => r.value);
  const all = await request('list');
  if (id)
    return jobAction(
      app,
      request,
      all.find((r) => r.id === id),
      'logs',
    );
  return ui.menu(
    'Background jobs · ' + app.host,
    [
      ...all.map((r) => option(r.name, r, [r.state, r.cwd, r.id].join(' · '))),
      option('+ Shell command', false),
      option('+ Slurm batch script', true),
    ],
    (job) => {
      if (typeof job === 'boolean') return startJob(app, request, job);
      return ui.menu(
        job.name,
        items({ logs: 'Logs', info: 'Details', ...(job.state === 'running' ? { stop: 'Stop job' } : {}) }),
        (action) => jobAction(app, request, job, action),
      );
    },
  );
}
async function startJob(app, request, slurm) {
  const { ui } = app;
  const job = await form(ui, {
    title: (slurm ? 'Slurm job' : 'Background job') + ' · ' + app.host,
    save: 'Run on ' + app.host,
    values: { cwd: app.cwd || '~', name: '', cmd: '' },
    fields: [
      field('name', 'Job name'),
      field('cwd', 'Working directory', '', { complete: true }),
      field('cmd', slurm ? 'Slurm batch script path' : 'Shell command', '', { complete: slurm, multiline: !slurm }),
    ],
    async submit({ name, cwd, cmd }) {
      if (!cmd.trim()) throw Error(slurm ? 'Enter a script path' : 'Enter a shell command');
      cwd = await app.path(cwd);
      await ui.confirm('Run on ' + app.host + ' · ' + cwd + '?', cmd);
      return request('run', { name, cwd, slurm, argv: slurm ? [cmd] : ['sh', '-c', cmd] });
    },
  });
  return ui.notice('Started · ' + job.id);
}
async function jobAction(app, request, j, action) {
  const { ui } = app;
  if (j === undefined) throw Error('Unknown job');
  if (action === 'info') return ui.view(j.name, j, 'code:json');
  if (action === 'stop') {
    await ui.confirm('Stop ' + j.name + ' · ' + app.host + '?');
    await request('stop', { jobId: j.id });
    return;
  }
  await ui.view(j.name, (await request('logs', { jobId: j.id })).text, 'code:txt');
}
export async function profiles(app, arg) {
  const { ui } = app;
  if (arg) return app.init({ profile: arg });
  return ui.menu(
    'Profiles',
    [option('+ Save current settings', ''), ...names('profile-').map((n) => option(n.slice(8), n.slice(8)))],
    async (name) => {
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
      return ui.menu(name, [option('Open', false), option('Delete', true)], async (remove) => {
        if (remove) {
          await ui.confirm('Delete profile ' + name + '?');
          return forget('profile-' + name);
        }
        return app.init({ profile: name });
      });
    },
  );
}
