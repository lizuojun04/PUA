import { interactionPanel } from './interaction-panel.js';
import { reviewArtifacts } from './artifact-review.js';
import { playback } from './playback.js';
import { copyMedia } from './media-copy.js';
import { syncNotifications } from './notifications.js';
import { availableAgent, nativeCommandHint } from './labels.js';
import { cycleHiveLayout } from './hive.js';
import { weeklyLimit } from './usage.js';
import { checkUpdates } from './harness-updates.js';
import { randomUUID } from 'node:crypto';
import { basename, resolve } from 'node:path';
import { dimensions } from '../agents/image-input.js';
import { markdownImage, syncImageRoute } from './markdown-image.js';
import { prepareImages, historyImage, mediaChanges } from './images.js';
import { promptAction, promptMime, pastePrompt } from './prompt-actions.js';
import { copyReply, copyText } from './clipboard.js';
import { connect, hostLabel } from './link.js';
import { UI, cancel, option } from './ui.js';
import { clientPlugins } from './plugins.js';
import { read, save, update, pane, paneFile, exec } from './config.js';
import { Transcript } from './transcript.js';
import { mergeSessions, pickWorkspace } from './sessions.js';
import { pendingRequests, respond, wasOffered } from './requests.js';
import { sidebar, navigation } from './navigation.js';
import { sessionOptions } from './session-options.js';
import { refreshCatalog } from './catalog.js';
import { commands, command, openTarget, visibleCommands } from './commands.js';

class SessionContext {
  get host() {
    return hostLabel(this.link);
  }
  get prefs() {
    return 'workspace-' + this.link.alias;
  }
  get id() {
    return JSON.stringify([this.link.alias, this.key || null, this.agent]);
  }
  get target() {
    return { host: this.link.alias, agent: this.agent, cwd: this.cwd, key: this.key, session: this.session };
  }
  get queueLabel() {
    return { host: 'PUA Host · ', adapter: 'PUA Adapter · ' }[this.caps?.queueOwner] ?? '';
  }
  get busy() {
    return !!this.log.activeTurn || ['running', 'requires-action'].includes(this.log.status);
  }
  get modelName() {
    const model = this.log.model || this.defaults?.model || this.caps?.models?.current || (this.key ? undefined : this.link?.preferences?.defaults?.[this.agent]?.model);
    const id = typeof model === 'object' ? model?.id : model;
    return model?.label || this.caps?.models?.options?.find(o => o.id === id)?.label || id;
  }
  get effortName() {
    const level = this.log.metrics.effort ?? this.caps?.effort?.current ?? this.defaults?.effort ?? (this.key ? undefined : this.link?.preferences?.defaults?.[this.agent]?.effort);
    return level || (this.key ? (this.caps?.effort ? 'default' : 'effort n/a') : undefined);
  }
  get current() {
    return this.agents.find((b) => b.id === this.agent);
  }
  call(op, data = {}, onProgress) {
    const scoped =
      [
        'result-image',
        'tool-detail',
        'history-older',
        'submit',
        'submission',
        'cancel',
        'permission',
        'question',
        'ask-answer',
        'capabilities',
        'configure',
        'mode',
        'model',
        'effort',
        'handoff',
        'compact',
        'context',
        'harness-usage',
        'inventory',
        'commands',
        'put-file',
        'init', 'account', 'goal', 'mcp-reconnect', 'mcp-toggle',
        'subagent-history', 'subagent-stop', 'task-output', 'task-stop',
        'instruction-file',
        'instruction-file-save',
      ].includes(op) ||
      (op === 'auth' && !data.backend);
    return this.link.call({ op, ...(scoped ? { key: this.key } : {}), ...data }, undefined, onProgress);
  }
  command(name, arg = '') {
    return command(this, name, arg);
  }
}

export class App extends SessionContext {
  links = new Map();
  log = new Transcript();
  agents = [];
  recent = [];
  live = [];
  images = new Map();
  uncertain = new Map();
  imageId = 0;
  settings = read('settings');
  generation = 0;
  constructor(send, version, renderer) {
    super();
    this.ui = new UI(send);
    this.version = version;
    this.renderer = renderer;
  }
  sessionView(target, snapshot) {
    const log = new Transcript();
    if (snapshot) log.apply(snapshot);
    return Object.assign(new SessionContext(), {
      foreground: this, ui: this.ui, link: this.link, agents: this.agents,
      agent: target.agent, session: target.session, key: target.key, cwd: snapshot?.cwd ?? target.cwd,
      log, caps: snapshot?.capabilities, header: () => this.header(),
    });
  }
  async connection(alias = '') {
    let link = this.links.get(alias);
    if (!link || link.closed) {
      const { lastChats, lastAgent } = link || {};
      let timer;
      link = await connect(alias, undefined, ({ backend }) => {
        if (!link || link.closed) return;
        link.usage?.delete(backend);
        if (this.link !== link || timer) return;
        timer = setTimeout(async () => {
          timer = undefined;
          if (link.closed || this.link !== link) return;
          try {
            await this.refresh();
          } catch (error) {
            if (!link.closed && this.link === link) this.ui.notice(error.message);
          }
        }, 120);
      });
      let proxyError = link.snapshot?.network?.error;
      let previousLibrary;
      const forgetDeleted = library => {
        const drafts = [];
        for (const [key, entry] of Object.entries(library || {})) {
          if (entry.deleted && !previousLibrary?.[key]?.deleted) {
            drafts.push(JSON.stringify([alias, key, key.split('/', 1)[0]]));
          }
        }
        previousLibrary = library;
        if (drafts.length) this.ui.send({ forgetMedia: drafts });
      };
      if (this.links.has(alias)) forgetDeleted(link.snapshot?.library);
      else previousLibrary = link.snapshot?.library;
      link.receiveState = ({ live, library, network }) => {
        syncImageRoute(this, link, network);
        forgetDeleted(library);
        if (this.link === link && network?.error !== proxyError) {
          this.ui.notice(network?.error ? 'Host proxy unavailable · ' + network.error : 'Host proxy reconnected');
        }
        proxyError = network?.error;
        for (const [agent, target] of link.lastChats || []) {
          if (library?.[target.key]?.deleted) link.lastChats.delete(agent);
        }
        link.live = live;
        if (this.link === link) {
          this.live = live;
          if (this.key && library?.[this.key]?.deleted) {
            this.home();
            this.ui.notice('Session deleted');
          } else {
            this.showRecent();
            this.header();
          }
        }
        this.ui.active?.onCatalog?.();
      };
      Object.assign(link, { lastChats, lastAgent });
      this.links.set(alias, link);
      syncImageRoute(this, link, link.snapshot?.network);
    }
    return link;
  }
  path(cwd) {
    return this.call('path', { cwd });
  }
  external(path) {
    return exec('xdg-open', [path]);
  }
  async image(path) {
    const bytes = Buffer.from(await this.call('read', { path, image: true }), 'base64');
    this.addImage(basename(path), bytes);
  }
  addImage(name, bytes) {
    if (this.key && !this.caps?.images) throw Error('This agent does not accept images');
    const info = dimensions(bytes);
    if (!info) throw Error('Choose PNG, JPEG, GIF or WebP');
    const imgs = this.images.get(this.id) || [];
    const id = ++this.imageId;
    const number = Math.max(0, ...imgs.map(img => img.number)) + 1;
    const base64 = bytes.toString('base64');
    imgs.push({ id, number, ...info, size: bytes.length, base64, name });
    this.images.set(this.id, imgs);
    this.ui.send({ attachImage: { id, number, base64 } });
  }
  removeImages(draft, ids) {
    const keep = this.images.get(draft)?.filter(img => !ids.includes(img.id));
    if (keep?.length) this.images.set(draft, keep);
    else this.images.delete(draft);
  }
  async clipboard() {
    this.ui.finish();
    this.ui.send({ pasting: true });
    try {
      await this.readClipboard();
    } finally {
      this.ui.send({ pasting: false });
    }
  }
  async readClipboard() {
    if (process.env.SSH_TTY || process.env.SSH_CONNECTION || process.env.SSH_CLIENT) {
      const { error, prompt, text, base64, extension, typed } = await this.ui.ask({ clipboard: true });
      try {
        if (error) throw Error(error);
        if (prompt) pastePrompt(this, prompt);
        else if (base64) this.addImage('Clipboard.' + extension, Buffer.from(base64, 'base64'));
        else this.ui.send({ insert: text });
      } finally {
        if (typed) this.ui.send({ insert: typed });
      }
      return;
    }
    const wayland = !!process.env.WAYLAND_DISPLAY;
    const clip = (mime) =>
      exec(
        wayland ? 'wl-paste' : 'xclip',
        wayland
          ? ['--no-newline', ...(mime ? ['--type', mime] : [])]
          : ['-selection', 'clipboard', '-o', ...(mime ? ['-t', mime] : [])],
        { encoding: 'buffer', maxBuffer: 8 * 1024 * 1024 },
      );
    const prompt = await clip(promptMime).catch(error => {
      if (error.code === 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER') throw error;
    });
    if (prompt?.stdout.length) return pastePrompt(this, prompt.stdout.toString());
    const png = await clip('image/png').catch(() => null);
    if (png?.stdout.length) this.addImage('Clipboard.png', png.stdout);
    else this.ui.send({ insert: (await clip()).stdout.toString() });
  }
  agentId(name) {
    const b = this.agents.find((b) =>
      [b.id, b.label].some((x) => x.toLowerCase() === name.toLowerCase()),
    );
    if (!b) throw Error('Unknown agent · ' + name);
    return b.id;
  }
  async pickAgent(exclude) {
    return this.ui.choose(
      'Choose agent',
      this.agents
        .filter((b) => availableAgent(b) && b.id !== exclude)
        .map((b) => option(b.label, b.id, b.activeChannel?.name || b.status)),
    );
  }
  async init(opts) {
    if (opts.profile) {
      const saved = read('profile-' + opts.profile, null);
      if (!saved) throw Error('Unknown profile · ' + opts.profile);
      opts = { ...saved, ...opts };
    }
    await this.selectHost(opts.host);
    const fallback = { auto: read(this.prefs).auto, ...this.link.preferences };
    this.agent = opts.agent
      ? this.agentId(opts.agent)
      : this.agents.find((a) => availableAgent(a) && a.id === fallback.defaultAgent)?.id || this.agent;
    this.cwd = opts.cwd
      ? await this.path(!opts.host && !opts.cwd.startsWith('~') ? resolve(opts.cwd) : opts.cwd)
      : fallback.base;
    this.defaults = { model: opts.model, mode: opts.mode, effort: opts.effort, channel: opts.channel };
    this.home();
    if (opts.key || opts.session || ((opts.agent || fallback.auto) && this.cwd))
      await this.open({ ...opts, cwd: this.cwd, agent: this.agent });
    else {
      this.ui.send({ panel: 'sessions' });
      if (this.link.snapshot?.network?.error) this.ui.notice('Host proxy unavailable · ' + this.link.snapshot.network.error);
      else if (opts.agent || fallback.auto) this.ui.notice('Choose /workspace or send a message to pick a folder');
    }
  }
  async selectHost(alias = '') {
    const next = await this.connection(alias);
    const { backends, live, maintenanceRevision } = await this.snapshot(next);
    next.maintenanceRevision = maintenanceRevision;
    Object.assign(next, { agents: backends, live });
    if (this.link) {
      const leaving = this.link.alias === alias ? next : this.link;
      leaving.lastAgent = this.key ? this.agent : undefined;
      this.detach();
    }
    if (this.link && this.link !== next) refreshCatalog(this, this.link, []);
    this.link = next;
    this.agents = backends;
    this.live = live;
    void checkUpdates(this).catch(() => {});
    const prefs = next.preferences || {};
    this.agent =
      backends.find((a) => a.id === prefs.defaultAgent && availableAgent(a))?.id || backends.find((a) => availableAgent(a))?.id;
    this.cwd = prefs.base;
    this.defaults = {};
    this.recent = [];
  }
  detach() {
    this.mediaCopy?.abort();
    this.generation++;
    if (this.key) this.call('detach').catch(() => {});
    this.key = this.session = this.git = undefined;
    this.log = new Transcript();
    this.caps = {};
  }
  home() {
    this.archived = false;
    this.detach();
    this.ui.send({ rows: [] });
    this.header();
    refreshCatalog(this, this.link, this.agents);
    this.showRecent();
  }
  newChat(agent, cwd = this.link.preferences?.base) {
    this.link.lastChats?.delete(agent);
    this.agent = agent;
    this.cwd = cwd;
    this.defaults = {};
    this.home();
  }
  async switchHost(alias) {
    if (alias === this.link.alias && !this.link.closed) return;
    await this.selectHost(alias);
    this.home();
    const { lastAgent, lastChats } = this.link;
    if (lastChats?.has(lastAgent)) await this.switchAgent(lastAgent);
  }
  async switchAgent(agent) {
    const previous = this.link.lastChats?.get(agent);
    if (previous) {
      if (previous.key === this.key && !this.link.closed) return;
      try {
        return await this.open(previous);
      } catch (e) {
        if (e.code !== 'not-live') throw e;
        if (previous.session && this.agents.find(b => b.id === agent)?.resumable) {
          return this.open({ ...previous, key: undefined });
        }
      }
    }
    this.newChat(agent);
  }
  showRecent() {
    this.recent = mergeSessions(this.live, this.link.catalog || [], true);
    if (this.key && this.log.firstPrompt) {
      const i = this.recent.findIndex(s => s.key === this.key);
      if (i >= 0 && !this.recent[i].title) this.recent[i] = { ...this.recent[i], title: this.log.firstPrompt };
    }
    const recent = sidebar(this);
    const signature = JSON.stringify(recent);
    if (signature === this.lastSidebar) return;
    this.lastSidebar = signature;
    this.ui.send({ recent });
  }
  async refreshRecent() {
    refreshCatalog(this, this.link, this.agents);
  }
  async snapshot(link) {
    const result = await link.call({ op: 'list', only: [] });
    const only = result.backends.filter((b) => b.unknown).map((b) => b.id);
    return only.length ? link.call({ op: 'list', only }) : result;
  }
  async reconnect() {
    const old = this.link, generation = this.generation;
    const link = await this.connection(old.alias);
    const { backends, live, maintenanceRevision } = await this.snapshot(link);
    if (old !== this.link || generation !== this.generation || this.working) return;
    const target = this.target;
    this.link = link;
    link.maintenanceRevision = maintenanceRevision;
    this.agents = link.agents = backends;
    this.live = link.live = live;
    this.ui.notice('');
    if (!target.key) return this.home();
    if (!live.some(s => s.key === target.key)) {
      if (!target.session) {
        this.log.status = 'Closed';
        this.header();
        return this.ui.notice('Session no longer running');
      }
      delete target.key;
    }
    await this.run(async () => {
      try {
        await this.open(target);
      } catch (e) {
        if (e === cancel) throw e;
        this.log.status = link.closed ? 'Reconnecting' : 'Disconnected';
        if (!link.closed) this.ui.notice(e.message + ' · /resume to reopen');
      }
    });
  }
  async refresh() {
    const link = this.link;
    const result = await this.snapshot(link);
    if (link !== this.link) return;
    this.live = link.live = result.live;
    const changed = link.maintenanceRevision !== result.maintenanceRevision;
    link.maintenanceRevision = result.maintenanceRevision;
    this.agents = link.agents = result.backends;
    if (!this.key && !this.agents.some(b => b.id === this.agent && availableAgent(b)))
      this.agent = this.agents.find(availableAgent)?.id;
    if (changed) {
      void checkUpdates(this).catch(() => {});
      if (this.key && !this.agents.find(b => b.id === this.agent)?.maintenance) {
        const generation = this.generation;
        void this.call('capabilities').then(caps => {
          if (generation === this.generation) { this.caps = caps; this.header(); }
        }).catch(() => {});
      }
    }
    const active = this.key && this.live.find(s => s.key === this.key);
    if (active?.title) this.log.title = active.title;
    refreshCatalog(this, link, this.agents);
    this.showRecent();
    this.header();
  }
  header(edits, rows) {
    if (this.previewing) return;
    syncNotifications(this);
    const { ui, log, current, settings } = this;
    const nativeCommands = (this.caps?.commands || []).filter(c => c.enabled !== false);
    const native = nativeCommands.map(c => {
      const name = c.invocation ?? c.name;
      const hint = nativeCommandHint(c);
      const description = name.startsWith('$') ? [current?.label || 'Agent', hint].filter(Boolean).join(' · ') : hint;
      return [name, description, c.source ?? this.agent];
    });
    const status =
      log.pending.size || log.status === 'requires-action'
        ? 'Waiting'
        : this.busy || log.hostActivity?.kind === 'compaction'
          ? 'Working'
          : log.outbox.size
            ? 'Sending'
            : this.key
              ? log.status || 'Ready'
              : 'Home';
    if (['Sending', 'Working', 'Waiting'].includes(status)) this.since ??= Date.now();
    else this.since = undefined;
    const head = {
      id: this.id,
      older: log.cursor != null,
      version: this.version,
      host: this.host,
      agentId: this.agent,
      agent: current?.label || 'Choose agent',
      cwd: this.cwd,
      session: !!this.key,
      key: this.key,
      model: this.modelName,
      channel: current?.activeChannel?.name,
      login: current?.apiKey ? 'API key' : current?.custom ? current.status : 'Official sign-in',
      effort: this.effortName,
      commandStates: Object.fromEntries(nativeCommands
        .filter(c => typeof c.active === 'boolean')
        .map(c => [c.name.replace(/^\//, '').replace(/^./, ch => ch.toUpperCase()), c.active])),
      stats: log.metrics.summary(),
      diagnostics: log.diagnostics.size,
      since: this.since && (log.metrics.start ?? this.since),
      stopTarget: this.stopTarget,
      sending: [...log.outbox.values()],
      title: log.title || this.recent.find(s => this.key && s.key === this.key)?.title || log.firstPrompt,
      status,
      activity: status === 'Working' ? log.activity : undefined,
      requests: pendingRequests(log),
      queued: log.queued.length,
      git: this.git,
      context: log.context ?? this.caps?.contextUsage,
      weekly: weeklyLimit(this),
      steer: this.caps?.steer,
      theme: settings.theme,
      keys: settings.keys,
      mouse: settings.mouse,
      running: this.live.filter((s) => s.status === 'running').length,
      waiting: this.live.filter((s) => s.status === 'requires-action').length,
    };
    this.windowTitle?.update(this, head, edits);
    const signature = JSON.stringify([head, native, this.caps?.configuration]);
    const plugins = clientPlugins();
    if (!rows && plugins === this.sentPlugins && signature === this.lastHeader) {
      if (edits?.length) ui.send({ edits });
      return;
    }
    this.lastHeader = signature;
    const active = this.key && this.live.find((s) => s.key === this.key);
    if (
      active &&
      ((log.title && active.title !== log.title) ||
        active.status !== log.status ||
        active.activeTurn !== log.activeTurn)
    ) {
      if (log.title) active.title = log.title;
      active.status = log.status;
      active.activeTurn = log.activeTurn;
      this.showRecent();
    }
    const own = Object.entries(visibleCommands(this)).map(([name, label]) => [
      this.caps?.commands?.some(c => c.name === name) ? 'pua:' + name : name, label, 'pua',
    ]);
    if (plugins !== this.sentPlugins) {
      head.plugins = plugins;
      this.sentPlugins = plugins;
    }
    ui.send({ head, edits, rows, commands: [...own, ...native] });
    if (pane) {
      const saved = { pid: process.pid, target: this.target };
      if (JSON.stringify(saved) !== this.savedPane) {
        this.savedPane = JSON.stringify(saved);
        save(paneFile(pane), saved);
      }
    }
  }
  async open(target, outbox) {
    const { key, session, agent, host } = target;
    const resuming = (session || key) && !target.fresh;
    if (resuming) this.ui.send({ resuming: { key, session, agent, host } });
    try {
      await this.attach(target, outbox);
    } finally {
      if (resuming) this.ui.send({ resuming: null });
    }
    if (this.log.pending.size && !this.ui.active) await respond(this);
  }
  async refreshCapabilities() {
    const { generation, caps } = this;
    const { commands } = caps;
    const request = this.capabilityRequest = Symbol();
    const current = () => generation === this.generation && request === this.capabilityRequest && this.caps === caps;
    try {
      const next = await this.call('capabilities');
      if (!current()) return;
      if (commands !== caps.commands) next.commands = caps.commands;
      this.caps = next;
      this.log.metrics.effort = next.effort?.current;
      this.header();
    } catch (error) {
      if (current()) this.ui.notice(error.message);
    }
  }
  async attach(target, outbox) {
    if (target.host !== undefined && target.host !== this.link.alias) {
      await this.selectHost(target.host);
      this.home();
    }
    const backend = target.agent ? this.agentId(target.agent) : this.agent;
    const sessionId = target.session;
    const { key } = target;
    const link = this.link;
    const defaults = backend === this.agent && !sessionId && !key ? this.defaults : {};
    let request;
    if (key) {
      request = { op: 'watch', key, deferCatalog: !target.fresh };
    } else {
      const cwd = target.cwd || (sessionId ? undefined : await pickWorkspace(this));
      if (defaults.channel !== undefined && defaults.channel !== (this.current?.activeChannel?.id ?? null)) {
        await this.ui.confirm(
          'Switch channel for ' + backend + ' on ' + this.host + '?',
          'This applies to future chats on this host.',
        );
        await this.call('channel-use', { backend, channelId: defaults.channel });
      }
      request = {
        op: 'open', backend, deferCatalog: !!sessionId,
        mode: defaults.mode,
        target: sessionId ? { kind: 'resume', sessionId, cwd } : { kind: 'create', cwd, additionalDirectories: target.additionalDirectories },
      };
    }
    let gen;
    let ready, fail;
    const attached = new Promise((resolve, reject) => {
      ready = resolve;
      fail = reject;
    });
    let initial = true;
    const agent = this.agents.find(b => b.id === backend);
    if (!key && sessionId && agent?.features?.supportsPreviewBeforeWake) {
      void link.call({ op: 'preview', backend, sessionId, cwd: target.cwd, limit: 40 }).then(page => {
        if (!initial || link !== this.link || this.nextSession || !page?.events?.length) return;
        const log = new Transcript();
        log.apply(page);
        if (!log.rows.length) return;
        this.previewing = true;
        const id = JSON.stringify([link.alias, backend + '/' + sessionId, backend]);
        const head = {
          id, host: this.host, session: true, agentId: backend, agent: agent.label, cwd: target.cwd,
          title: this.recent.find(s => s.backendId === backend && s.sessionId === sessionId)?.title,
          status: 'Resuming',
        };
        this.windowTitle?.update(this, head);
        this.ui.send({ rows: log.rows, commands: [], head });
      }).catch(() => {});
    }
    link
      .call(request, (frame) => {
        if (!initial && gen !== this.generation) return;
        if (frame.op === 'closed') {
          if (initial) return fail(Error('Session ended before attach'));
          link.lastChats.delete(this.agent);
          this.log.outbox.clear();
          this.log.pending.clear();
          if (this.answering !== undefined) this.ui.dismiss();
          this.log.status = 'Closed';
          this.log.activeTurn = null;
          this.header();
          if (!this.reloading) this.ui.notice('Session closed · /resume to reopen');
          return;
        }
        if (initial) {
          gen = ++this.generation;
          this.previewing = false;
          this.log = new Transcript();
          if (outbox) this.log.outbox = outbox;
          else this.since = undefined;
          this.key = frame.key;
          this.session = frame.sessionId;
          if (this.agent !== frame.backendId) this.archived = false;
          this.agent = frame.backendId;
          refreshCatalog(this, link, this.agents);
          this.live = [
            {
              key: frame.key,
              instanceId: frame.instanceId,
              title: frame.title,
              sessionId: frame.sessionId,
              backendId: frame.backendId,
              status: frame.status,
              lastActive: Date.now(),
              cwd: frame.cwd,
            },
            ...this.live.filter((s) => s.key !== frame.key),
          ];
          this.cwd = frame.cwd;
          (link.lastChats ??= new Map()).set(this.agent, this.target);
          this.caps = frame.capabilities;
          if (this.caps?.olderHistory) this.log.cursor = 0;
          this.git = undefined;
          this.showRecent();
        }
        const before = this.log.firstPrompt;
        const rows = this.log.rows;
        if (!initial && frame.events) mediaChanges(this, frame.events);
        const edits = this.log.apply(frame);
        if (!initial) for (const event of frame.events || []) {
          if (event.type === 'review.changed' && this.ui.active?.review)
            this.ui.answer({ id: this.ui.active.id, step: 'refresh' });
          if (event.type === 'configuration.changed' && !event.parentCallId) void this.refreshCapabilities();
          if (event.type === 'commands.changed' && !event.parentCallId) this.caps.commands = event.commands;
        }
        if (initial && this.caps?.effort) this.log.metrics.effort = this.caps.effort.current;
        if (!before && this.log.firstPrompt) this.showRecent();
        if (initial || this.log.rows !== rows) this.header(undefined, this.log.rows);
        else this.header(edits);
        if (this.answering !== undefined && !this.log.pending.has(this.answering)) this.ui.dismiss();
        if (!initial && this.log.pending.size && !this.working && !this.ui.active) this.offerAnswer();
        if (initial) {
          initial = false;
          ready();
        }
      })
      .then(() => {
        if (initial) fail(Error('Session ended before attach'));
      })
      .catch((e) => {
        if (initial) fail(e);
        else if (gen === this.generation) {
          this.log.outbox.clear();
          this.log.activeTurn = null;
          this.log.status = 'Reconnecting';
          this.log.pending.clear();
          if (this.answering !== undefined) this.ui.dismiss();
          this.header();
          this.ui.notice('Reconnecting to PUA Host…');
        }
      });
    try {
      await attached;
    } catch (e) {
      initial = false;
      if (this.previewing) {
        this.previewing = false;
        this.header(undefined, this.log.rows);
      }
      throw e;
    }
    if (this.caps?.catalogPending) void this.refreshCapabilities();
    if (this.cwd) {
      if (link.preferences) void link.call({ op: 'preferences', changes: { folder: this.cwd, remember: true } })
        .catch(e => this.ui.notice(e.message));
      void this.call('git', { cwd: this.cwd })
        .then((s) => {
          if (gen !== this.generation) return;
          const [branch, ...files] = s.trim().split('\n');
          this.git = branch.slice(3).split('...')[0] + (files.length ? ' *' + files.length : '');
          this.header();
        })
        .catch(() => {});
    }
    for (const field of ['model', 'effort']) if (defaults[field]) await this.call(field, { [field]: defaults[field] });
    if (defaults.model || defaults.effort) {
      this.caps = await this.call('capabilities');
      this.log.metrics.effort = this.caps.effort?.current;
      this.header();
    }
    this.defaults = {};
  }
  async send(text, queue, imageIds, imageOffsets, attachments) {
    const draft = this.id;
    const pending = this.images.get(draft);
    const selected = imageIds ? imageIds.map(id => pending?.find(img => img.id === id)) : pending;
    if (selected?.some(img => !img)) throw Error('Attachment missing. Paste the image again.');
    if (selected?.some(img => img.loading)) throw Error('Wait for the images to load before sending.');
    if (selected?.some(img => img.unavailable)) throw Error('Image unavailable. Remove the attachment or paste it again.');
    const signature = JSON.stringify([text, queue, selected?.map(img => img.id), imageOffsets, attachments]);
    const previous = this.uncertain.get(draft);
    if (previous?.signature === signature) {
      const receipt = await this.call('submission', { clientMessageId: previous.id });
      if (receipt.state === 'received') throw Error('Host is still processing this message');
      this.uncertain.delete(draft);
      if (receipt.state === 'accepted') {
        if (selected) this.removeImages(draft, selected.map(img => img.id));
        return this.ui.notice('Already received by Host');
      }
      if (receipt.state !== 'refused') throw Error('Delivery unknown. Check the conversation before sending again.');
    }
    const clientMessageId = randomUUID();
    const { outbox } = this.log;
    const imageMarks = selected?.map((img, i) => [imageOffsets?.[i] ?? Buffer.byteLength(text), img.number]);
    outbox.set(clientMessageId, {
      kind: 'user', text, ...(imageMarks?.length ? { imageMarks } : {}),
    });
    this.header();
    let placement, submittedTo;
    try {
      if (!this.key) {
        if (!this.agent) this.agent = await this.pickAgent();
        const cwd = this.cwd || (await pickWorkspace(this));
        await this.open({ agent: this.agent, cwd }, outbox);
        if (selected?.length) {
          this.images.set(this.id, pending);
          this.images.delete(draft);
        }
      }
      const images = selected?.length ? await prepareImages(selected, this.caps?.images, this.renderer) : undefined;
      images?.forEach((image, i) => { image.mark = imageMarks[i]; });
      placement = this.busy ? (queue || !(images?.length ? this.caps.steerImages : this.caps.steer) ? 'followup' : 'steer') : 'turn';
      submittedTo = this.id;
      const result = await this.call('submit', { placement, input: { clientMessageId, text, images, attachments } });
      if (!result.accepted) throw Error(result.reason || 'Input was declined');
      if (result.completed || result.review || result.panel) {
        outbox.delete(clientMessageId);
        if (selected) this.removeImages(this.id, selected.map(img => img.id));
        this.header();
        return result.panel ? { panel: result.panel } : result.review;
      }
      if (result.command) placement = 'command';
    } catch (e) {
      if (submittedTo && (this.link.closed || e.code === 'submission-unknown'))
        this.uncertain.set(submittedTo, { signature, id: clientMessageId });
      outbox.delete(clientMessageId);
      this.header();
      throw e;
    }
    if (selected) this.removeImages(this.id, selected.map(img => img.id));
    if (placement === 'followup') {
      this.ui.notice(this.queueLabel + 'Queued for next turn');
    }
  }
  get stopTarget() {
    const { activeTurn, instanceId } = this.log;
    return this.key && activeTurn ? { instanceId, turnToken: activeTurn.turnToken } : undefined;
  }
  async stop(confirmed) {
    const target = this.stopTarget;
    if (!target) throw Error('No active turn');
    if (confirmed && (confirmed.instanceId !== target.instanceId || confirmed.turnToken !== target.turnToken))
      throw Error('The selected turn has ended');
    this.ui.dismiss();
    await this.call('cancel', { target });
  }
  offerAnswer() {
    const question = this.log.pending.values().next().value;
    if (!question || wasOffered(question)) return;
    void this.run(() => respond(this));
  }
  async run(work, ticket) {
    if (this.working) return;
    this.working = true;
    this.ui.wait();
    try {
      await work();
    } catch (e) {
      if (ticket) this.ui.send({ rejected: ticket });
      if (e !== cancel) this.ui.notice(e.stderr?.trim() || e.message);
    } finally {
      this.ui.finish();
      this.working = false;
      if (this.link) this.header();
      if (this.nextSession) {
        const event = this.nextSession;
        this.nextSession = undefined;
        await this.input(event);
      } else if (this.log.pending.size) this.offerAnswer();
    }
  }
  async input(event) {
    if (event.action === 'notificationView') {
      const gained = this.notificationView?.focused === false && event.view.focused;
      this.notificationView = { ...this.notificationView, ...event.view };
      if (gained) this.windowTitle?.focus(this);
      return syncNotifications(this);
    }
    if (event.id) {
      if (this.working && this.ui.active?.id === event.id) this.ui.wait();
      return this.ui.answer(event);
    }
    if (event.action === 'menuSearch') {
      const menu = this.ui.active;
      if (menu?.id === event.menu) menu.onSearch?.(event);
      return;
    }
    if (event.action === 'sortSessions') {
      const sessionOrder = this.settings.sessionOrder === 'name' ? 'recent' : 'name';
      update('settings', { sessionOrder });
      this.settings.sessionOrder = sessionOrder;
      return this.showRecent();
    }
    if (event.action === 'hiveLayout') return cycleHiveLayout(this, event.menu);
    if (event.action === 'olderHistory') {
      const { log } = this;
      if (event.draft !== this.id || log.loading || log.cursor == null) return;
      const request = log.loading = {};
      try {
        const page = await this.call('history-older', { instanceId: log.instanceId, cursor: log.cursor });
        if (this.log !== log || log.loading !== request) return;
        const prepend = log.prepend(page.events);
        log.cursor = page.next;
        this.ui.send({ prepend, older: log.cursor != null });
        this.header();
      } catch (error) {
        if (log === this.log && log.loading === request) {
          this.ui.send({ older: true });
          this.ui.notice(error.message);
        }
      } finally { if (log.loading === request) log.loading = false; }
      return;
    }
    if (event.action === 'toolDetail') {
      const { log } = this, row = log.rows[event.row];
      if (event.draft !== this.id || !row?.detailRef || event.instance !== row.detailRef) return;
      try {
        const full = new Transcript();
        full.apply(await this.call('tool-detail', { instanceId: row.detailRef, callId: row.callId }));
        const tool = full.rows[full.tools.get(row.callId)];
        const at = log.rows.indexOf(row);
        if (tool && log === this.log && at >= 0) {
          log.rows[at] = tool;
          this.header([[at, tool]]);
        }
      } catch (error) {
        if (log === this.log) this.ui.notice(error.message);
      }
      return;
    }
    if (event.action === 'playback') return playback(this, event);
    if (event.action === 'copyMedia') return copyMedia(this, event);
    if (event.action === 'markdownImage') return markdownImage(this, event);
    if (event.action === 'historyImage') return historyImage(this, event);
    if (event.action === 'removeImages') return this.removeImages(event.draft, event.ids);
    if (event.action === 'copyFormula' || event.action === 'copyBlock' || event.action === 'copy') {
      if (event.draft !== this.id) return;
      this.mediaCopy?.abort();
      if (event.action === 'copy') return copyReply(this, event.prompt);
      const label = event.selection ? 'selection' : event.action === 'copyBlock' ? 'code block' : 'LaTeX';
      return this.ui.notice(await copyText(this.ui, event.text, label));
    }
    if (event.action === 'stop') return this.stop(event.target).catch((e) => this.ui.notice(e.message));
    if (event.action === 'refreshRecent') {
      this.sidebarVisible = event.visible;
      if (event.visible) await Promise.all([this.refreshRecent(), this.refresh()]);
      return;
    }
    if (event.action === 'complete') {
      const prefix = event.text.slice(0, event.text.lastIndexOf('/') + 1) || '~/';
      try {
        const dir = await this.call('dir', { cwd: prefix });
        const files = dir.files.filter((f) => f.dir && f.name.startsWith(event.text.split('/').pop()));
        if (files.length) this.ui.send({ complete: prefix + files[0].name + '/', id: event.menu, field: event.field });
      } catch (e) {
        this.ui.notice(e.stderr?.trim() || e.message);
      }
      return;
    }
    if (this.working) {
      if (event.action === 'recent' && !this.ui.active) {
        this.nextSession = event;
        return;
      }
      if (event.action === 'paste') this.ui.send({ pasting: false });
      return this.ui.send({ notice: 'Operation pending', rejected: event.ticket });
    }
    await this.run(async () => {
      if (event.action === 'answer') {
        if (event.draft !== this.id) return;
        return respond(this, event.requestId);
      }
      if (event.action === 'promptAction') return promptAction(this, event);
      if (event.action === 'sessionOptions') return sessionOptions(this, event.value);
      if (event.action === 'recent') return openTarget(this, event.value, event.open);
      if (event.action === 'paste') return this.clipboard();
      if (event.action === 'files') return this.command('files');
      if (event.action === 'quick') {
        if (event.name === 'archives' || (event.name === 'resume' && event.arg && this.archived)) {
          this.archived = event.name === 'archives';
          return this.showRecent();
        }
        if (event.name === 'menu') return navigation(this.ui, commands, (name) => this.command(name));
        return this.command(event.name, event.arg);
      }
      const { text, queue, imageIds } = event;
      const match = text.match(/^\/(\S+)\s*([\s\S]*)$/);
      if (match) {
        const explicit = match[1].startsWith('pua:');
        const name = explicit ? match[1].slice(4) : match[1];
        if (!explicit && this.caps?.catalogPending && Object.hasOwn(commands, name)) {
          const { generation, caps } = this;
          const existing = caps.commands;
          const catalog = await this.call('commands');
          if (generation !== this.generation) throw Error('Session changed while resolving the command.');
          if (existing === this.caps.commands) this.caps.commands = catalog.commands;
        }
        if (!imageIds?.length && Object.hasOwn(commands, name) && (explicit || !this.caps?.commands?.some(c => c.name === name))) {
          this.ui.send({ accepted: event.ticket });
          return this.command(name, match[2]);
        }
        const review = await this.send(text, queue, imageIds, event.imageOffsets);
        this.ui.send({ accepted: event.ticket });
        if (review) {
          try {
            if (review.panel) await interactionPanel(this, review.panel);
            else await reviewArtifacts(this, review);
          }
          catch (e) { if (e !== cancel) this.ui.notice(e.message); }
        }
      } else {
        if (!imageIds?.length && text.startsWith('!')) {
          const cwd = this.cwd || (await pickWorkspace(this));
          const out = await this.call('shell', { cwd, text: text.slice(1) });
          this.ui.send({ accepted: event.ticket });
          return this.ui.view('Shell · ' + cwd, out, 'code:txt');
        }
        await this.send(text, queue, imageIds, event.imageOffsets);
        this.ui.send({ accepted: event.ticket });
      }
    }, event.ticket);
  }
}
