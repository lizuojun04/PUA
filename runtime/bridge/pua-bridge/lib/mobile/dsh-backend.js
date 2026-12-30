import { goalControls } from '../agents/harnesses/dsh/goals.js';
import { permissionModes } from '../agents/harnesses/dsh/permissions.js';
import { randomUUID } from 'node:crypto';
import { dshChannelProfile } from '../agents/harnesses/dsh/channel.js';

export class DshBackend {
  id = 'dsh';
  descriptor = { label: 'DSH', settingsPage: 'providers' };
  policy = { sessionChannel: true };
  bundled = true;
  #engine;
  #sessions = new Map();
  #focused = false;
  #closing;
  #opening = 0;
  #closed = false;

  constructor(engine, distribution) {
    this.distribution = distribution;
    this.#engine = engine;
    engine.onEvents = (id, events) => {
      const session = this.#sessions.get(id);
      if (!session) return;
      session.receive(events);
      if (session.status === 'disposed' && this.#sessions.get(id) === session) {
        this.#sessions.delete(id);
        void this.#release();
      }
    };
    engine.onChange = () => {
      if (!engine.endpoint) {
        for (const session of this.#sessions.values()) session.ended();
        this.#sessions.clear();
      }
      this.onExtensionChange?.();
    };
  }

  get extension() { return this.#engine.endpoint && { sessionSource: true, settings: this.#engine.endpoint }; }
  mcpCatalog() { return this.#engine.catalog(); }
  async detect() { return this.distribution?.detect() ?? { installed: true }; }

  async #ready() {
    await this.#closing;
    if (this.#closed) throw new Error('adapter-closed');
    if (this.distribution && !this.distribution.detect().installed) throw new Error('not-installed');
    return this.#engine.start();
  }

  async #release() {
    if (this.#focused || this.#sessions.size || this.#opening || this.#closed) return;
    if (!this.#closing) this.#closing = this.#engine.stop().finally(() => { this.#closing = undefined; });
    await this.#closing;
  }

  async focus(selected) {
    this.#focused = selected && (!this.distribution || this.distribution.detect().installed);
    if (this.#focused) await this.#ready();
    else await this.#release();
  }

  catalog = {
    actions: () => ({ fork: true }),
    delete: async sessionId => {
      this.#opening++;
      try {
        await this.#ready();
        await this.#engine.request({op:'delete',sessionId});
      } finally { this.#opening--; await this.#release(); }
    },
    preview: async (sessionId, { limit }) => this.#engine.endpoint
      ? this.#engine.request({ op: 'preview', sessionId, limit }) : undefined,
    list: async ({ cwd }) => this.#engine.endpoint ? this.#engine.request({ op: 'list', cwd }) : [],
  };

  async open(target, host) {
    this.#opening++;
    const sessionId = target.kind === 'resume' ? target.sessionId : randomUUID();
    try {
      await this.#ready();
      const route = host.modelChannel();
      const info = await this.#engine.request({
        ...(route && { channel: { ...dshChannelProfile(route.channel, route.gatewayEndpoint), token: route.token } }),
        op: 'open', sessionId, resume: target.kind === 'resume', cwd: target.cwd ?? host.cwd,
        servers: host.mcpServers ?? [],
      });
      const session = new DshSession(sessionId, info, message => this.#engine.request({ ...message, sessionId }), async () => {
        if (this.#sessions.get(sessionId) !== session) return;
        this.#sessions.delete(sessionId);
        try { await this.#engine.request({ op: 'close', sessionId }); }
        finally { await this.#release(); }
      });
      this.#sessions.set(sessionId, session);
      return session;
    } finally {
      this.#opening--;
      await this.#release();
    }
  }

  async dispose() {
    this.#closed = true;
    await (this.#closing ?? this.#engine.stop());
  }
}

class DshSession {
  queueInHub = true;
  #listeners = new Set();
  #seed;
  #request;
  #release;
  #model;
  #effort;
  constructor(sessionId, { cwd, events, model, effort, goals, presets }, request, release) {
    this.ref = { backendId: 'dsh', sessionId };
    this.cwd = cwd;
    this.status = 'idle';
    this.#seed = events;
    this.#model = model;
    this.#effort = effort;
    this.#request = request;
    this.#release = release;
    const answer = (requestId, value) => request({ op: 'answer', requestId, value })
      .catch(() => this.receive([{ type: 'notice', level: 'error', text: 'dsh-answer-failed' }]));
    this.capabilities = {
      embeddedContext: true,
      images: { limits: { mediaTypes: ['image/jpeg','image/png','image/webp','image/gif'],
        maxImagesPerMessage: 20, maxImageBytes: 2097152, maxMessageImageBytes: 2097152 } },
      permissions: { respond: answer },
      ...(presets && { modes: permissionModes(presets, request, events => this.receive(events)) }),
      questions: { respond: answer, cancel: id => answer(id, null) },
      fork: { fork: (anchor, title) => request({ op:'fork', atSeq:Number(anchor), title }) },
      ...(goals && { goals: goalControls(request, events => this.receive(events)) }),
      rename: { rename: title => request({ op: 'rename', title }) },
      effort: {
        current: () => this.#effort.current,
        levels: () => this.#effort.levels,
        set: effort => request({ op: 'effort', effort }),
      },
      models: {
        current: () => ({ model: this.#model }),
        list: () => request({ op: 'models' }),
        set: ({ model }) => request({ op: 'model', model }),
      },
    };
  }
  async history() {
    const events = this.#seed;
    this.#seed = [];
    return events;
  }
  subscribe(listener) {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }
  receive(events) {
    if (events[0]?.type === 'dsh.presets') return this.capabilities.modes?.update(events[0].presets);
    for (const event of events) {
      if (event.type === 'session.status') this.status = event.status;
      if (event.type === 'model.changed') this.#model = event.model;
      if (event.type === 'effort.changed') this.#effort = { current: event.effort, levels: event.levels };
    }
    for (const listener of this.#listeners) listener(events);
  }
  async submit({ text, clientMessageId, images = [], attachments = [] }, placement) {
    const content = [{ type: 'text', text }];
    for (const image of images) content.push({
      type: 'image', mediaType: image.mediaType, name: image.name, data: (await image.read()).toString('base64'),
    });
    const files = attachments.map(({ name, base64 }) => ({ name, data: base64 }));
    return this.#request({ op: 'prompt', files, requestId: clientMessageId, mode: placement === 'steer' ? 'steer' : 'queue', content });
  }
  cancel() { return this.#request({ op: 'cancel' }); }
  ended() { this.receive([{ type: 'session.status', status: 'disposed' }]); }
  async dispose() {
    this.#listeners.clear();
    this.status = 'disposed';
    await this.#release();
  }
}
