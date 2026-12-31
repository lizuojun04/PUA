import { AgentError } from '../agents/errors.js';

const fail = code => { throw new AgentError(code, code); };

export function delegationTools(ids) {
  const agents = { type: 'array', minItems: 1, uniqueItems: true,
    items: { type: 'string', ...(ids.length && { enum: ids }) },
    description: 'Target Harness IDs on this Host. Include yourself only if requested.' };
  return ['grant', 'revoke'].map(action => ({
    name: 'mcp_' + action,
    description: (action === 'grant' ? 'Grant' : 'Revoke') +
      ' access to an existing MCP for the specified agents across all workspaces on this Host. Use only on explicit user request. Host policy may require approval. Process sharing is unchanged.',
    inputSchema: { type: 'object', properties: { name: { type: 'string', description: 'Exact MCP server name' }, agents },
      required: ['name', 'agents'], additionalProperties: false },
  }));
}

export async function delegate(access, actor, approve, action, { name, agents }, signal) {
  const policy = access.agentPolicy;
  if (policy.mode === 'off') fail('mcp-policy-off');
  const ids = access.agentIds();
  if (typeof name !== 'string' || !name || !Array.isArray(agents) || !agents.length ||
      !agents.every(id => ids.includes(id)) || new Set(agents).size !== agents.length) fail('mcp-invalid');
  const row = (await access.list()).servers.find(s => s.name === name);
  if (!row?.available || agents.some(id => row.excludedAgents.includes(id))) fail('mcp-ineligible');
  const operation = AbortSignal.any([signal, policy.controller.signal]);
  const accepted = policy.mode === 'allow' || await approve?.({ actor, action, name, agents }, operation);
  const check = () => {
    if (operation.aborted || policy !== access.agentPolicy) fail('mcp-cancelled');
    if (agents.some(id => !access.agentIds().includes(id))) fail('mcp-ineligible');
  };
  check();
  if (!accepted) fail('mcp-rejected');
  const selected = new Set(row.agents);
  for (const id of agents) {
    if (action === 'grant') selected.add(id);
    else selected.delete(id);
  }
  if (row.agents.length !== selected.size)
    await access.save({ name, version: row.version, agents: [...selected], shared: row.shared }, undefined, check);
  return { name, agents, status: action === 'grant' ? 'granted' : 'revoked' };
}
