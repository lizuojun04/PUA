import { isAbsolute } from 'node:path';
import { action, done, input, panel, select, text } from '../../session-panels.js';

export function sharing(api) {
  const title = 'Shared plugins';
  const audience = ['PRIVATE', 'UNLISTED', 'LISTED'];
  const list = async () => {
    let data;
    try { ({ data } = await api.call('plugin/share/list', {})); }
    catch (error) {
      if (/chatgpt authentication required/i.test(error.message))
        return done('Sign in with ChatGPT on this host to manage shared plugins.');
      throw error;
    }
    const entries = new Map();
    for (const { plugin, localPluginPath } of data) {
      const remotePluginId = plugin.shareContext?.remotePluginId ?? plugin.remotePluginId;
      if (remotePluginId) entries.set(plugin.name + ' · ' + remotePluginId, {
        ...plugin.shareContext, remotePluginId, pluginPath: localPluginPath, name: plugin.name,
      });
    }
    return { title, state: entries, components: entries.size ? [select('item', 'Plugin', [...entries.keys()])]
      : [text('Shares', 'None')], actions: [
      ...(entries.size ? [action('inspect', 'View share')] : []), action('new', 'Share a plugin folder'),
    ] };
  };
  const editor = (state, error) => ({
    title: state.name || 'Share a local plugin', state,
    components: [
      ...(error ? [text('Invalid entry', error)] : []),
      ...(state.upload ? [input('path', 'Absolute plugin directory on this host', state.pluginPath)] : []),
      { ...select('visibility', 'Discoverability', state.canPublishToWorkspace === false && state.discoverability !== 'LISTED'
        ? audience.slice(0, 2) : audience), value: state.discoverability ?? 'PRIVATE' },
      text('Access', 'Enter user, group or workspace IDs, one per line. Owners are managed separately.'),
      { ...input('targets', 'Type ID role (example: user abc reader)', state.targets), required: false },
    ],
    actions: [action('publish', state.upload ? 'Upload plugin' : 'Replace access',
      state.upload ? 'Upload the contents of this folder to the native plugin service with the selected visibility and access?'
        : 'Replace the entire audience of this shared plugin, including any removed entries?')],
  });
  return panel('plugin-share', title, list, async ({ action: id, values, state }) => {
    if (id === 'new') return editor({ upload: true });
    if (id === 'inspect') {
      const item = state.get(values.item);
      return { title: item.name, state: item, components: [
        text('Visibility', item.discoverability ?? 'Unknown'), text('URL', item.shareUrl || 'Unavailable'),
        ...(item.sharePrincipals ?? []).map(p => text(p.name, p.principalType + ' · ' + p.principalId + ' · ' + p.role)),
      ], actions: [
        action('checkout', 'Get local copy', 'Check out this plugin on the session host?'),
        ...(item.sharePrincipals && item.discoverability ? [action('edit', 'Edit access'), action('update','Upload new version')] : []),
        action('delete', 'Delete share', 'Delete this remote share for every recipient?'),
      ] };
    }
    const { remotePluginId } = state;
    if (id === 'checkout') {
      const result = await api.call('plugin/share/checkout', { remotePluginId });
      return { title, components: [text(result.pluginName, result.pluginPath)] };
    }
    if (id === 'delete') {
      await api.call('plugin/share/delete', { remotePluginId });
      return done('Share deleted.');
    }
    if (id === 'edit' || id === 'update') {
      const targets = state.sharePrincipals.filter(p => p.role !== 'owner')
        .map(p => [p.principalType, p.principalId, p.role].join(' ')).join('\n');
      return editor({ ...state, upload: id === 'update', targets });
    }
    const draft = { ...state, pluginPath: values.path, discoverability: values.visibility, targets: values.targets };
    if (state.upload && !isAbsolute(values.path)) return editor(draft, 'Choose an absolute path.');
    const shareTargets = [];
    for (const entry of values.targets.split('\n').filter(line => line.trim())) {
      const match = /^(user|group|workspace)\s+(\S+)\s+(reader|editor)$/.exec(entry.trim());
      if (!match) return editor(draft, 'Expected type, ID and reader or editor on each line.');
      shareTargets.push({ principalType: match[1], principalId: match[2], role: match[3] });
    }
    const params = { remotePluginId, discoverability: values.visibility, shareTargets };
    if (state.upload) {
      const result = await api.call('plugin/share/save', { ...params, pluginPath: values.path });
      return { title, components: [text('Share URL', result.shareUrl)] };
    }
    const result = await api.call('plugin/share/updateTargets', params);
    return { title, components: [text('Visibility', result.discoverability),
      ...result.principals.map(p => text(p.name, p.role))] };
  });
}
