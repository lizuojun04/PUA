import { registerHooks } from 'node:module';
import { pathToFileURL } from 'node:url';

const entry = pathToFileURL(process.argv[1]).href;
const channel = 'kimi-control';
const send = message => { if (process.connected) process.send({ channel, ...message }); };

async function audioModels(session) {
  const models = await session.klient.global.kosong.listModels();
  return models.filter(m => m.capabilities?.includes('audio_in')).map(m => m.model);
}

function observe(session, services) {
  const loop = () => services(session.sessionId).loop;
  const { prompt, steer } = session.agent;
  const withAudio = args => args.input.some(p => p.type === 'audio_url');
  session.agent.prompt = args => withAudio(args) ? loop().submit(args) : prompt(args);
  session.agent.steer = args => withAudio(args) ? Promise.resolve(loop().notifyClient({
    role: 'user', content: args.input, attributes: { origin: { kind: 'user' }, promptId: args.promptId },
  })) : steer(args);
  const prepare = session.preparePromptContent.bind(session);
  session.preparePromptContent = async blocks => {
    if (!blocks.some(b => b.type === 'audio')) return prepare(blocks);
    const pending = { aborted: false };
    session.pendingPromptAborts.add(pending);
    try {
      if (!(await audioModels(session)).includes(session.currentModelId)) throw new Error('The current Kimi model does not accept audio');
      const content = [];
      for (const block of blocks) {
        if (block.type === 'audio') {
          const store = session.resolveMediaStore(session.sessionId);
          const url = await store.put({ bytes: Buffer.from(block.data, 'base64'), mimeType: block.mimeType,
            filename: 'audio.' + block.mimeType.split('/')[1].replace(/[^a-z0-9]/gi, '') });
          content.push({ type: 'audio_url', audioUrl: { url } });
        } else {
          const parts = await prepare([block]);
          if (!parts) return;
          content.push(...parts);
        }
        if (pending.aborted) return;
      }
      return content;
    } finally { session.pendingPromptAborts.delete(pending); }
  };

  const notify = running => session.conn.sessionUpdate({ sessionId: session.sessionId,
    update: { sessionUpdate: 'session_info_update', _meta: { puaExternalTurn: running } } });
  const active = new Set();
  session.subscriptions.push(
    session.agent.events.on('turn.started', ({ turnId }) => {
      if (!session.agentStartedTurnIds.has(turnId)) return;
      active.add(turnId);
      if (active.size === 1) void notify(true);
    }),
    session.agent.events.on('turn.ended', ({ turnId }) => {
      if (active.delete(turnId) && !active.size) void notify(false);
    }),
  );
  const cancel = session.cancel.bind(session);
  session.cancel = () => {
    if (!active.size) return cancel();
    for (const turnId of active) void session.agent.cancel({ turnId });
  };
}

function connect(server, services) {
  const wire = server.wireSession.bind(server);
  server.wireSession = async id => {
    const session = await wire(id);
    observe(session, services);
    return session;
  };
  async function run({ sessionId, operation, args }) {
    const live = server.sessions.get(sessionId);
    if (!live) throw new Error('Session not attached');

    const { goal, agents } = services(sessionId);
    switch (operation) {
      case 'get': return goal.getGoal();
      case 'set': case 'replace': {
        const { objective, tokenBudget } = args;
        if (operation === 'replace') await goal.editGoalObjective({ objective });
        else await goal.createGoal({ objective });
        if (tokenBudget != null) await goal.setBudgetLimits({ budgetLimits: { tokenBudget } });
        break;
      }
      case 'pause': await goal.pauseGoal({}); break;
      case 'resume': await goal.resumeGoal({ continueIfPaused: true, continueIfBlocked: true }); break;
      case 'clear': await goal.cancelGoal({}); break;
      case 'audio': return { current: live.currentModelId, models: await audioModels(live) };
      case 'tasks': {
        const result = [];
        for (const { agentId } of agents.list()) {
          if (!agents.handleOf(agentId)) continue;
          for (const t of await live.session.agent(agentId).getTasks({ activeOnly: false })) {
            if (t.detached) result.push({ agentId, taskId: t.taskId, kind: t.kind,
              status: t.status, description: t.description, stopReason: t.stopReason });
          }
        }
        return result;
      }
      case 'output': case 'stop': {
        const [agentId, taskId] = args.split('/');
        if (!agents.handleOf(agentId)) throw new Error('The task owner has exited');
        const agent = live.session.agent(agentId);
        if (operation === 'output') return agent.getTaskOutput({ taskId, tail: 65536 });
        if (!(await agent.getTasks({activeOnly: true})).some(t => t.taskId === taskId && t.detached))
          throw new Error('Task no longer running in this session');
        await agent.stopTask({ taskId });
        return true;
      }
      default: throw new Error('Unknown Kimi operation');
    }
    return goal.getGoal();
  }
  process.on('message', request => {
    if (request?.channel !== channel) return;
    const { id } = request;
    run(request).then(result => send({ id, result }), error => send({ id, error: error.message }));
  });
  process.channel.unref();
  send({ id: 'ready' });
}

// Kimi ships its ACP and KAP implementations in one ESM bundle with no named exports.
// Bind the live KAP services inside that child only, before it accepts ACP sessions.
const hook = registerHooks({
  load(url, context, next) {
    const loaded = next(url, context);
    if (url !== entry) return loaded;
    hook.deregister();
    const skillsOnly = new URL(import.meta.url).searchParams.has('skills');
    const skill = 'if (intent.kind === "skill") return this.driveSkillActivation(intent.skillName, intent.args);';
    const source = loaded.source.toString().replace(skill, `
      if (intent.kind === "skill" && blocks.some(block => block.type === "image")) {
        const input = await this.preparePromptContent(blocks);
        if (!input) return { stopReason: "cancelled" };
        this.assertNoActiveTurn();
        const promptId = randomUUID();
        const launch = () => this.agent.promptWithSkills({
          input, promptId, skills: [{ name: intent.skillName, args: intent.args }]
        });
        return ${skillsOnly ? 'this.driveLaunch(launch())' : 'this.driveLaunch(promptId, launch)'};
      }
      ${skill}`);
    if (skillsOnly) return { ...loaded, source };
    const marker = 'resolveServer(server);';
    if (!source.includes(marker) || !source.includes('IAgentGoalService')) return loaded;
    globalThis[Symbol.for(channel)] = connect;
    const bind = `globalThis[Symbol.for("kimi-control")](server, id => {
      const agents = getLiveSessionById(core.accessor, id).accessor.get(IAgentLifecycleService);
      const main = agents.handleOf("main");
      return { agents, goal: main.accessor.get(IAgentGoalService), loop: agentLoopServiceView(main) };
    });`;
    return { ...loaded, source: source.replace(marker, bind + marker) };

  },
});
