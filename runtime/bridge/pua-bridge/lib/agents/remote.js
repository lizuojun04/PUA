import { mobileAgents } from '../agents/pua-home.js';
import { mountMobileChild } from '../mobile/child.js';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { AgentError, AgentHub } from './hub.js';
import { agentFailure, agentString, createAgentCommands, runAgentCommand } from './commands.js';
import { takeFrames, watchFrames } from './link.js';
import { remoteAgentError, watchAgent } from './watch.js';
import { mcpEntries } from './dsh-mcp-source.js';
import { McpAccess, connectMcp } from './mcp-access.js';

import { readAgentImage } from './image-bytes.js';


const SERVICE = 'dshGoAgents';
export const AGENT_REMOTE_METADATA = {
  package: 'pua-bridge', face: 'host', schemas: [],
  model: { services: [], events: [], objects: [] },
  invocations: ['call', 'watch', 'image'].map(method => ({
    id: `pua-bridge#agentBackends/${method}`, service: SERVICE, namespace: 'agentBackends', method,
    invocation: { kind: 'direct' },
    parameters: [{ name: 'request', wire: 'request', source: 'json', codec: { mode: 'src-json' } }],
    cancellation: { parameter: 'signal' }, result: { mode: 'src-json' },
    ...(method === 'watch' ? { mode: 'stream' } : {}),
  })),
};

function owner(ctx) {
  const peer = ctx.invocation?.peer;
  if (peer?.principal?.kind !== 'owner' || !peer.signal || peer.signal.aborted) {
    throw new AgentError('owner-required', 'a live owner connection is required');
  }
  return peer;
}

export function createAgentRemote(ctx, { getHub }) {
  const service = {
    ctx,
    async call(request, signal) {
      try {
        owner(this.ctx);
        if (signal?.aborted) throw new AgentError('cancelled', 'agent command was cancelled before dispatch');
        if (request?.op === 'frames') return { ok: true, result: takeFrames(getHub(), request) };
        return await runAgentCommand(createAgentCommands(getHub()), request);
      } catch (error) { return { ok: false, error: agentFailure(error) }; }
    },
    watch(request, signal) {
      try {
        const peer = owner(this.ctx);
        const node = agentString(request?.node, 64);
        if (node) return watchFrames(getHub(), node, [signal, peer.signal]);
        if (request?.hostState === true) return watchAgent(getHub(), null, [signal, peer.signal], { hostState: true });
        const backend = agentString(request?.catalog, 128);
        if (backend) return watchAgent(getHub(), null, [signal, peer.signal], { backend, cwd: agentString(request.cwd) || undefined });
        const key = agentString(request?.key, 1024);
        if (!key) throw new AgentError('bad-request', 'key is required');
        return watchAgent(getHub(), key, [signal, peer.signal]);
      } catch (error) { throw remoteAgentError(error); }
    },
    async image(request, signal) {
      try {
        const peer = owner(this.ctx);
        const key = agentString(request?.key, 1024), id = agentString(request?.id, 1024);
        if (!key || !id) throw new AgentError('bad-request', 'key and image id are required');
        const { bytes } = await readAgentImage(getHub(), key, id, signal ?? peer.signal);
        return { base64: Buffer.from(bytes).toString('base64') };
      } catch (error) { throw remoteAgentError(error); }
    },
  };
  Object.defineProperty(service, Symbol.for('cordis.tracker'), { value: { property: 'ctx', associate: SERVICE } });
  service.typertRemote = { service, serviceKey: SERVICE, namespace: 'agentBackends' };
  return service;
}

export function mountAgentHost(ctx, { hub: injected, skips } = {}) {
  if (process.env.DSH_GO_MOBILE_CHILD === '1' && process.send) {
    mountMobileChild(ctx, skips);
    return { getHub() { throw new AgentError('unsupported', 'Use the local agent service'); } };
  }
  const dataRoot = mobileAgents();
  let hub = injected, disposed = false;
  const getHub = () => {
    if (disposed) throw new AgentError('disposed', 'agent hub is closed');
    if (hub) return hub;
    hub = new AgentHub({
      dataRoot, logger: ctx.logger, peers: [dsh],
      mcpAccess: new McpAccess(dataRoot, () => mcpEntries(ctx),
        settings => connectMcp(ctx.get('profileContext')?.installAnchor, settings)),
    });

    return hub;
  };
  const dsh = {
    owns: key => key.startsWith('dsh/'),
    agents: async () => ctx.get('sessionController') ? [{ id: 'dsh', label: 'DSH' }] : [],
    sessions: () => (ctx.get('agents')?.list() ?? [])
      .filter(agent => agent.session.header.origin !== 'subagent' && !skips?.(agent))
      .map(({ status }) => ({ agent: 'dsh', busy: status !== 'idle', waiting: status === 'requires-action' })),
  };
  ctx.on('agent/status', () => hub?.hive?.look());
  ctx.provide(SERVICE, createAgentRemote(ctx, { getHub }));
  ctx.inject(['typert'], registryCtx => { registryCtx.get('typert').register(AGENT_REMOTE_METADATA); });
  ctx.effect(() => async () => {
    disposed = true;
    await hub?.dispose();
  }, 'pua-bridge: agent sessions');
  return { getHub };
}
