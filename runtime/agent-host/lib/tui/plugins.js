import { homedir } from 'node:os';
import { join } from 'node:path';
import { pluginManifests } from '../agents/plugin-manifests.js';
import { read, update } from './config.js';
import { option } from './ui.js';

const reserved = new Set(['terminal', 'tide', 'night', 'plain']);
let cached;
let packs, skipped;
export function clientPlugins(refresh = false) {
  if (!cached || refresh) {
    skipped = [];
    const plugins = pluginManifests(join(homedir(), '.pua', 'plugins'), (dir, reason) => skipped.push({ dir, reason }), ['theme','icons','markdown']);
    packs = plugins.flatMap(({ manifest: { id, name, theme, icons, markdown } }) => {
      if (reserved.has(id) || !(theme || icons || markdown)) return [];
      return [{ id, name, theme, icons, markdown }];
    });
    const { disabledFences = [], disabledIcons = [] } = read('settings');
    cached = packs.map(p => ({
      ...p, markdown: disabledFences.includes(p.id) ? undefined : p.markdown,
      icons: disabledIcons.includes(p.id) ? undefined : p.icons,
    }));
  }
  return cached;
}

export async function localPlugins({ ui, settings }) {
  const plugins = clientPlugins(true);
  const rows = plugins.map(({ id, name, theme, icons, markdown }) =>
    option(name, id, [theme && 'Theme', icons && 'Icons', markdown && 'Markdown'].filter(Boolean).join(' · ') || 'Off'));
  const id = await ui.choose('Local plugins', [option('Reload from disk', ''), ...rows],
    ['~/.pua/plugins', ...skipped.map(({ dir, reason }) => dir + ' · ' + reason)].join('\n'));
  if (!id) {
    clientPlugins(true);
    return;
  }
  const pack = packs.find(p => p.id === id);
  const active = plugins.find(p => p.id === id);
  const options = [];
  if (pack.theme) options.push(option(settings.theme === id ? 'Use Terminal' : 'Use theme', 'theme'));
  if (pack.icons) options.push(option(active.icons ? 'Disable icons' : 'Enable icons', 'disabledIcons'));
  if (pack.markdown) options.push(option(active.markdown ? 'Disable Markdown' : 'Enable Markdown', 'disabledFences'));
  const markers = Object.keys(pack.markdown?.callouts ?? {}).map(name => `[!${name.toUpperCase()}]`);
  const key = await ui.choose(pack.name, options, [...Object.keys(pack.markdown?.fences ?? {}), ...markers].join(' · '));
  if (!key) return;
  if (key === 'theme') settings.theme = settings.theme === id ? 'terminal' : id;
  else {
    const disabled = new Set(settings[key]);
    if (!disabled.delete(id)) disabled.add(id);
    settings[key] = [...disabled];
  }
  update('settings', { [key]: settings[key] });
  clientPlugins(true);
}
