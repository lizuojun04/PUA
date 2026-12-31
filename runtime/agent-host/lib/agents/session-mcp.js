import { randomUUID } from 'node:crypto';
import { AgentError } from './errors.js';
import { resting } from './harness-maintenance.js';

export class McpApprovals {
  #pending = new Map();

  constructor(emit) {
    this.emit = emit;
  }

  request = ({ actor, name, agents, action }, signal) => {
    if (signal.aborted) return false;
    const requestId = 'pua-mcp-' + randomUUID();
    const grant = action === 'grant';
    const verb = grant ? 'Grant' : 'Revoke';
    const request = {
      requestId, toolName: 'mcp_' + action, title: verb + ' MCP access?',
      description: actor + ' requests ' + action + ' of ' + JSON.stringify(name) + ' for ' + agents.join(', ') +
        '. Applies to all workspaces on this Host until changed.',
      input: { server: name, agents, requestedBy: actor },
      options: [{ id: 'reject', kind: 'reject', label: 'Reject' }, { id: action, kind: 'allow-once', label: verb + ' access' }],
    };
    return new Promise(resolve => {
      const cancel = () => finish('cancelled');
      const finish = outcome => {
        this.#pending.delete(requestId);
        signal.removeEventListener('abort', cancel);
        this.emit({ type: 'permission.settled', requestId, outcome, time: Date.now() });
        resolve(outcome === 'allow-once');
      };
      this.#pending.set(requestId, { action, finish });
      signal.addEventListener('abort', cancel, { once: true });
      this.emit({ type: 'permission.request', request, time: Date.now() });
    });
  };

  respond(id, { kind, optionId }) {
    const pending = this.#pending.get(id);
    if (!pending) return false;
    const accept = kind === 'allow-once';
    if ((!accept && kind !== 'reject') || (optionId && optionId !== (accept ? pending.action : 'reject')))
      throw new AgentError('bad-request', 'Choose one of the offered MCP access options.');
    pending.finish(accept ? 'allow-once' : 'rejected');
    return true;
  }

  cancel() {
    for (const { finish } of this.#pending.values()) finish('cancelled');
  }
}

export function mcpChanges(live, servers) {
  const mcp = live.lent?.mcp;
  if (!mcp) return;
  const rows = servers.filter(row => row.agents.includes(live.backendId));
  const changed = rows.length !== mcp.allowed.size || rows.some(row => mcp.allowed.get(row.name) !== row.revision);
  if (changed) return rows;
}

export function reloadChoices(lives, servers) {
  return [...lives].filter(live => mcpChanges(live, servers)).map(live => ({
    key: live.key, instanceId: live.instanceId, backendId: live.backendId,
    title: live.title || live.session.ref.sessionId, idle: resting(live),
  }));
}

export function refreshNativeMcp(live, update, notify, report) {
  if (!update) { live.nextMcp = undefined; return; }
  if (!live.nextMcp || !resting(live)) return;
  const session = live.session;
  const rows = mcpChanges(live, live.nextMcp);
  live.nextMcp = undefined;
  if (!rows) return;
  live.refreshingMcp = true;
  Promise.resolve().then(async () => {
    const { mcp, specs } = live.lent;
    const applied = await update(session.capabilities.native, specs(rows), mcp.allowed, rows);
    if (!applied || live.session !== session) return;
    mcp.update(rows);
    await live.commands.discover(true);
  }).catch(report).finally(() => {
    live.refreshingMcp = false;
    notify();
    refreshNativeMcp(live, update, notify, report);
  });
}
