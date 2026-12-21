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

export async function maintenance(app, b, list, reload = false) {
  const { ui, link } = app;
  let version;
  if (!reload) {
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
      (info.source === 'managed' ? 'PUA managed' : 'External') + ' · ' + info.current + ' → ' + version +
      '\nIdle sessions will reconnect. Finish active tasks first.');
  } else {
    await ui.confirm('Reload ' + b.label + ' on ' + app.host + '?',
      'Refresh the runtime after an external update or sign-in. Idle sessions will reconnect.');
  }
  if (link !== app.link) throw cancel;
  return installation(app, b.label, async report => {
    const result = await app.call(reload ? 'backend-reload' : 'backend-update',
      { backend: b.id, ...(version && { version }) }, report);
    if (app.link === link) {
      link.updates?.delete(b.id);
      await list();
      if (app.key && app.agent === b.id) {
        app.caps = await app.call('capabilities');
        app.header();
      }
    }
    return result;
  }, false, reload ? 'Reload' : 'Update');
}
