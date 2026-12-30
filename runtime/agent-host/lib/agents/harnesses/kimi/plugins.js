import { AgentError } from '../../errors.js';

export const nativePlugins = {
  verbs: { list: [], install:['{target}'], enable:['{target}'], disable:['{target}'], uninstall:['{target}'], 'marketplace-list':[] },
  service({ action, target }) {
    return {
      args: ['web', '--port', '0', '--json'],
      async receive(line, signal) {
        if (!line.startsWith('{')) return;
        const { origin, token } = JSON.parse(line);
        if (!/^http:\/\/127\.0\.0\.1:\d+$/.test(origin) || !token) throw new Error('Invalid endpoint');
        const path = action === 'marketplace-list' ? '/marketplace' : ['list','install'].includes(action) ? '' :
          '/' + encodeURIComponent(target) + ':' + (action === 'uninstall' ? 'remove' : action);
        const res = await fetch(origin + '/api/v1/plugins' + path, { signal, redirect:'error',
          headers:{Authorization:'Bearer ' + token, 'Content-Type':'application/json'},
          ...(!action.endsWith('list') && { method:'POST', body:JSON.stringify(action === 'install' ? {source:target} : {}) }) });
        const reply = await res.json();
        if (!res.ok || !reply.data) throw new AgentError('plugin-failed', 'Kimi refused ' + action + ' (' + res.status + ')');
        if (!action.endsWith('list')) return 'Completed · ' + action;
        return (reply.data.plugins ?? reply.data.entries).map(row =>
          [row.id ?? row.marketplace_id, row.display_name, row.version,
            row.enabled === undefined ? '' : row.enabled ? 'enabled' : 'disabled'].filter(Boolean).join(' · ')).join('\n') || 'No plugins';
      },
    };
  },
};
