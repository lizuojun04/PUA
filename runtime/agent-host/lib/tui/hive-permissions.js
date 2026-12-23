import { option } from './ui.js';

export function permissionModes(agent) {
  const modes = {
    codex: { auto: 'Default', 'read-only': 'Read only', 'full-access': 'Full access' },
    claude: { default: 'Default', acceptEdits: 'Accept edits', plan: 'Plan' },
    'acp:agy': { default: 'Default', 'accept-edits': 'Accept edits', auto: 'Auto', plan: 'Plan' },
  };
  if (agent === 'codex') return modes.codex;
  return { ...(modes[agent] || { default: 'Default' }), bypassPermissions: 'Bypass permissions' };
}

// Hive membership alone never authorizes changes to another Host's MCP policy.
async function accessLink(app, host, agent) {
  if (!agent.host || agent.host === host) return app.link;
  const open = [...app.links.values()].find(l => !l.closed && l.hiveId === agent.host);
  if (open) return open;
  const local = await app.connection('');
  const { hosts } = await local.call({ op: 'hosts', action: 'list' });
  const choices = hosts.filter(h => h.linked).map(h => option(h.alias, h.alias));
  const device = agent.on || agent.host;
  if (!choices.length) throw Error('On ' + device + ', grant ' + (agent.label || agent.agent)
    + ' access in /mcp → Servers and agent access → peers, then retry.');
  const alias = await app.ui.choose('Connect to ' + device + ' for permissions', choices,
    'Select its SSH alias. The Host ID will be checked before requesting access.');
  const link = await app.connection(alias);
  link.hiveId = (await link.call({ op: 'room-list' })).host;
  if (link.hiveId !== agent.host) throw Error(alias + ' is not ' + device + '. Select the matching host.');
  return link;
}

export async function prepareHiveAccess(app, host, agents) {
  const requests = new Map();
  for (const a of agents.filter(a => a.needsPeers)) {
    const link = await accessLink(app, host, a);
    if (!requests.has(link)) requests.set(link, { device: link.alias || a.on || app.host, ids: [] });
    requests.get(link).ids.push(a.agent || a.id);
  }
  const grants = [];
  for (const [link, { device, ids }] of requests) {
    const { servers } = await link.call({ op: 'mcp-access' });
    const row = servers.find(s => s.name === 'peers');
    if (!row?.available) throw Error('The peers MCP server is unavailable on ' + device);
    const missing = ids.filter(id => !row.agents.includes(id));
    if (missing.length) grants.push({ link, device, row, missing });
  }
  if (!grants.length) return;
  await app.ui.confirm('Grant persistent peers access?', [
    'Hive needs the peers MCP server to assign work and collect answers.',
    'These agents will be able to contact other agents in future sessions too. Revoke access in /mcp.',
    ...grants.map(g => g.device + ' · ' + g.missing.join(', ')),
  ].join('\n'));
  for (const { link, row, missing } of grants) {
    await link.call({ op: 'mcp-access-set', name: 'peers', version: row.version,
      agents: [...row.agents, ...missing], shared: row.shared });
  }
}
