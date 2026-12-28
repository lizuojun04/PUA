import { hostLabel } from './link.js';
import { form, choice, field, section } from './form.js';
import { grouped, cancel, option, items } from './ui.js';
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

export function hostName({ ui, link }) {
  const system = link.snapshot?.hostname || link.info.hostname;
  const current = hostLabel(link);
  return form(ui, {
    title: 'Host name · ' + current,
    values: { name: current === system ? '' : current },
    fields: [
      section('System hostname · ' + system),
      ...(link.alias && !link.alias.startsWith('@') ? [section('SSH alias · ' + link.alias)] : []),
      field('name', 'Host name', system),
      section('Shared across clients · Leave blank to use the system hostname'),
    ],
    submit: ({ name }) => link.call({ op: 'host-name', name }),
  });
}

export async function hosts(app, manage, arg) {
  const { ui } = app;
  const local = await app.connection('');
  const directory = () => Promise.all([local.call({ op: 'hosts', action: 'list' }), local.call({ op: 'devices' })]);
  let known, devices, initialRevision;
  do {
    initialRevision = local.snapshot?.directoryRevision;
    [{ hosts: known }, { devices }] = await directory();
  } while (initialRevision !== local.snapshot?.directoryRevision);
  const active = app.link.alias;
  if (active && !active.startsWith('@') && !known.some(h => h.alias === active))
    known.push({ alias: active });
  const build = () => {
    const rows = [option(hostLabel(local), '', 'This computer')];
    for (const h of known) {
      const link = app.links?.get(h.alias);
      const name = (!link?.closed && link?.snapshot?.hostName) || h.name || h.alias;
      const kind = h.desktop ? 'GUI credentials' : h.linked ? 'Hive' : h.saved ? 'Saved · SSH' : 'SSH';
      rows.push(option(name, h.alias, name === h.alias || h.desktop ? kind : kind + ' · ' + h.alias));
    }
    for (const device of devices.filter((d) => d.dial))
      rows.push(option(device.name, '@' + device.id, device.online ? 'Paired' : 'Offline'));
    const selected = rows.find(row => row.value === active);
    if (selected) selected.label = '✓ ' + selected.label;
    return manage ? grouped(rows, [option('Paired devices', ':devices'), option('+ Add SSH host', ':add')]) : rows;
  };
  const open = (alias) => known.find(h => h.alias === alias)?.desktop ? ui.notice('This host uses credentials stored in the GUI. Connect there or add an OpenSSH alias.') : hostOptions(app, local, known, devices, manage, alias);
  if (arg) return open(arg);
  let rows = build();
  const title = manage ? 'Manage hosts' : 'Switch host';
  const detail = manage ? '' : 'Manage hosts and devices in Settings or /hosts.';
  let selected = Math.max(0, rows.findIndex(row => row.value === active));
  let revision = 0;
  local.directoryChanged = async () => {
    const current = ++revision;
    try {
      const [result, paired] = await directory();
      if (current !== revision) return;
      known = result.hosts;
      devices = paired.devices;
      rows = build();
      if (ui.active?.directory) ui.send({ update: ui.active.id, sessionRows: rows });
    } catch (e) { if (current === revision) ui.notice(e.message); }
  };
  try {
    for (;;) {
      const pending = ui.ask({ title, rows, detail, selected, directory: true });
      ui.active.directory = true;
      const answer = await pending;
      const alias = answer.value ?? rows[answer.index]?.value;
      selected = rows.findIndex(row => row.value === alias);
      if (selected < 0) { selected = 0; continue; }
      try { return await open(alias); }
      catch (error) { if (error !== cancel) throw error; }
    }
  } finally {
    revision++;
    local.directoryChanged = undefined;
  }
}

async function hostOptions(app, local, known, devices, manage, alias) {
  const { ui } = app;
  if (alias === ':devices') {
    return ui.menu(
      'Paired devices',
      grouped(
        [option('Show pairing QR code', ':invite'), option('+ Pair with a computer', null)],
        devices.map(d => option(d.name, d, d.online ? 'Connected' : 'Offline')),
      ),
      async (device) => {
        if (!device) {
          const link = await ui.prompt('Paste the pairing link from your computer', '', { secret: true });
          await ui.confirm('Join this computer?', 'Only accept pairing links from a trusted host.');
          await local.call({ op: 'devices', action: 'join', link });
        } else if (device === ':invite') {
          await invite(ui, local);
        } else {
          return ui.menu(
            device.name,
            [option('Remove pairing', 'remove')],
            async () => {
              await ui.confirm('Remove ' + device.name + '?');
              await local.call({ op: 'devices', action: 'remove', device: device.id });
              return hosts(app, true);
            },
          );
        }
        return hosts(app, true);
      },
    );
  }
  if (alias === ':add') {
    const name = await ui.prompt('OpenSSH host · ~/.ssh/config');
    await ui.confirm('Install or reuse PUA on ' + name + '?');
    await local.call({ op: 'hosts', action: 'add', alias: name });
    return hosts(app, false, name);
  }
  if (manage) {
    const current = alias === app.link.alias;
    const ssh = alias && !alias.startsWith('@');
    const host = known.find(h => h.alias === alias);
    const device = devices.find(d => '@' + d.id === alias);
    if (alias.startsWith('@') && !device) throw Error('Unknown paired device');
    const name = current ? app.host : device?.name || host?.name || alias || hostLabel(local);
    const actions = {};
    if (!current || app.link.closed) actions.use = 'Connect';
    if (ssh) actions[host?.linked ? 'unlink' : 'link'] = (host?.linked ? '✓ ' : '  ') + 'Keep Hive connected';
    const options = grouped(
      items(actions),
      current ? items({ hostName: 'Host name', limits: 'Session limits', release: 'Close live sessions' }) : [],
      host?.saved ? [option('Remove saved alias', 'remove')] : [],
    );
    return ui.menu(name, options, async (op) => {
      if (op === 'hostName') return hostName(app);
      if (op === 'use') return app.switchHost(alias);
      if (op === 'release') return app.command('release');
      if (op === 'limits') return sessionLimits(app);
      if (op === 'remove') {
        await ui.confirm('Remove saved alias ' + alias + '?', host.linked ? 'This also disconnects the background Hive link.' : '');
      } else {
        if (op === 'link') await ui.confirm('Keep ' + alias + ' in Hive after the last window closes?',
          'The local PUA Host keeps the connection until you turn this off or restart the Host.');
        else await ui.confirm('Stop keeping ' + alias + ' in Hive?', 'Open connections will still appear in Hive.');
      }
      await local.call({ op: 'hosts', action: op, alias });
      const status = { remove: 'Alias removed', link: 'Background Hive enabled', unlink: 'Background Hive disabled' };
      ui.notice(status[op] + ' · ' + alias);
    });
  }
  return app.switchHost(alias);
}

async function sessionLimits(app) {
  const { maxLive, idleMinutes } = await app.call('settings');
  return form(app.ui, {
    title: 'Host session limits · ' + app.host,
    values: { max: String(maxLive), idle: String(idleMinutes) },
    fields: [
      choice(
        'max',
        'Maximum live sessions',
        Object.fromEntries([1, 2, 3, 4, 5, 6, 7, 8, 12, 16, 24, 32, maxLive].map(n => [n, String(n)])),
      ),
      choice('idle', 'Idle minutes', { 0: 'Immediately', 5: '5', 10: '10', 30: '30', 60: '60' }),
    ],
    submit: (v) => app.call('settings', { ...(Number(v.max) !== maxLive && { maxLive: Number(v.max) }), ...(Number(v.idle) !== idleMinutes && { idleMinutes: Number(v.idle) }) }),
  });
}

export async function profiles(app, arg) {
  const { ui } = app;
  if (arg) return app.init({ profile: arg });
  return ui.menu(
    'Profiles',
    grouped([option('+ Save current settings', '')], names('profile-').map(n => option(n.slice(8), n.slice(8)))),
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
