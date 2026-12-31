import { installation } from './installation.js';
import { cancel, option } from './ui.js';

export async function checkUpdates(app, refresh = false) {
  const link = app.link;
  const { updates } = await app.call('backend-updates', { refresh });
  if (link !== app.link) throw cancel;
  link.updates = new Map(updates.map(item => [item.backend, item]));
  app.showRecent();
  return updates;
}

export function installDetails(backend, detail) {
  return [
    detail,
    backend.features?.installNotice === 'thirdParty' &&
      'Community packages run on this host and can access the selected model and workspace.',
    backend.enabled === false && 'The agent will remain disabled after installation.',
  ].filter(Boolean).join('\n');
}

export async function maintenance(app, b, list, action) {
  const { ui, link } = app;
  const reload = action === 'reload', exact = action === 'version', verified = action === 'verified';
  let version;
  if (exact || verified) {
    let current = b.installed ? link.updates?.get(b.id)?.current || b.version : undefined;
    if (verified) {
      version = b.verifiedVersion;
    } else {
      const releases = await app.call('backend-versions', { backend: b.id });
      if (link !== app.link) throw cancel;
      current = releases.current;
      version = await ui.choose('Install version · ' + b.label, releases.versions.map(v =>
        option((v === current ? '✓ ' : '  ') + v, v,
          [v === releases.latest && 'Latest', v === b.verifiedVersion && 'Verified'].filter(Boolean).join(' · '))),
        current && 'Current · ' + current);
      if (version === current) throw cancel;
    }
    await ui.confirm((verified ? 'Install verified ' : 'Install ') + b.label + ' on ' + app.host + '?',
      installDetails(b, current ? current + ' → ' + version + '\nIdle sessions will reconnect. Finish active tasks first.' : version));
  } else if (!reload) {
    const { updates } = await app.call('backend-updates', { backend: b.id, refresh: true });
    if (link !== app.link) throw cancel;
    const info = updates[0];
    if (!info) throw Error('Installation changed. Rescan agents.');
    (link.updates ??= new Map()).set(b.id, info);
    app.showRecent();
    if (info.error) throw Error('Unable to check for updates. Check the host network.');
    if (!info.latest || !info.current || (info.available && !info.canUpdate)) {
      await ui.view(b.label, [info.latest && 'Latest · ' + info.latest,
        'Update with the original installer, then choose Reload runtime.'].filter(Boolean).join('\n'));
      throw cancel;
    }
    if (!info.available) {
      await ui.view(b.label, info.current + ' · Up to date');
      throw cancel;
    }
    version = info.latest;
    await ui.confirm('Update ' + b.label + ' on ' + app.host + '?',
      installDetails(b, (info.source === 'managed' ? 'PUA managed' : 'External') + ' · ' + info.current + ' → ' + version +
      '\nIdle sessions will reconnect. Finish active tasks first.'));
  } else {
    await ui.confirm('Reload ' + b.label + ' on ' + app.host + '?',
      'Refresh the runtime after an external update or sign-in. Idle sessions will reconnect.');
  }
  if (link !== app.link) throw cancel;
  return installation(app, b.label,
    report => app.call(reload ? 'backend-reload' : 'backend-update',
      { backend: b.id, ...(version && { version }), ...(exact && { exact }), ...(verified && { verified }) }, report),
    reload ? 'Reload' : exact || verified ? 'Install' : 'Update',
    async () => {
      if (app.link !== link) return;
      link.updates?.delete(b.id);
      await list();
      if (app.link !== link || !app.key || app.agent !== b.id) return;
      const generation = app.generation;
      const caps = await app.call('capabilities');
      if (app.link === link && generation === app.generation) {
        app.caps = caps;
        app.header();
      }
    });
}
