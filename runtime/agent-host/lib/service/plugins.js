import { join } from 'node:path';
import { stripVTControlCharacters } from 'node:util';
import { DEFAULT_DATA_ROOT, callHost, findHost } from '../instance.js';
import { pluginManifests } from '../agents/plugin-manifests.js';
import { bundledPlugins } from '../agents/harness-plugins.js';
import { clientPlugins } from '../tui/plugins.js';
import { SERVICE_PATH } from './install.js';

export async function plugins(action = 'list') {
  if (action === 'reload') {
    const host = await findHost();
    if (!host) throw Error('Host offline. Start it to load plugins.');
    const result = await callHost(host, SERVICE_PATH, { method: 'POST', body: JSON.stringify({ action: 'restart-idle' }) });
    if (!result.ok) throw Error('Host could not schedule reload (HTTP ' + result.status + ')');
    console.log('Host reload scheduled for idle. Reopen the client or reload local plugins in Settings.');
    return;
  }
  if (action !== 'list') throw Error('Usage: pua plugins list|reload');
  // Inspect packages without importing executable plugin entry points.
  const root = join(DEFAULT_DATA_ROOT, 'plugins');
  const installed = pluginManifests(root, (dir, reason) => console.error(stripVTControlCharacters(dir + ' · ' + reason)));
  for (const id of bundledPlugins.keys()) console.log('Bundled   ' + id);
  for (const { manifest } of installed) {
    if (manifest.harness || manifest.provider || manifest.panels)
      console.log('Host      ' + manifest.id + '  ' + manifest.name + '  ' + manifest.capabilities.join(', '));
  }
  for (const p of clientPlugins()) console.log('Client    ' + p.id + '  ' + p.name);
}
