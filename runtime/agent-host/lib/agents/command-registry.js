import { InteractionPanels } from './interaction-panels.js';
import { isDeepStrictEqual } from 'node:util';
import { sideConversation } from './side-conversation.js';
import { ArtifactReview } from './artifact-review.js';
import { AgentError } from './errors.js';
import { invocation } from './command-actions.js';

// Only a leading command token is dispatchable. Paths and inline references remain prose.
const slash = /^\/([^\s/]+)(?:\s+([\s\S]*))?$/u;
const nameOf = name => name.replace(/^\//, '');
const rejected = (code, reason) => ({ accepted: false, dropped: true, code, reason });

export class CommandRegistry {
  #live;
  #policy;
  #publish;
  #revision = 0;
  #entries = new Map();
  #ready = false;
  #loading;
  #pending = new Map();
  #side;
  #reviews;
  #panels;
  #extensions;

  constructor(live, policy, publish, library, submit, extensions) {
    this.#panels = new InteractionPanels(live);
    this.#extensions = extensions;
    this.#live = live;
    this.#policy = policy;
    this.#publish = publish;
    this.#reviews = new ArtifactReview(live, library, submit, publish);
  }

  get busy() { return this.#pending.size > 0 || this.#reviews.busy || this.#panels.busy; }

  close() {
    this.#panels.close();
    ++this.#revision;
    for (const controller of this.#pending.values()) controller.abort();
    this.#pending.clear();
    this.#side = undefined;
    this.#ready = false;
    this.#loading = undefined;
    this.#entries.clear();
  }

  #install(commands) {
    this.#ready = true;
    const { session } = this.#live;
    const { capabilities } = session;
    const entries = new Map();
    const add = (row, name, aliasOf) => {
      if (!name || /[\s/]/u.test(name) || entries.has(name)) return;
      const { description, argumentHint, active, enabled, disabledReason, execute, review, panel } = row;
      const spelling = invocation(name);
      const info = { name, ...(name !== spelling && { invocation: spelling }), ...(aliasOf && { aliasOf }),
        ...(description && { description }), ...(argumentHint && { argumentHint }),
        ...(active !== undefined && { active }), ...(enabled === false && { enabled, disabledReason }),
        ...((execute || review || panel) && { execution: 'host' }), ...(review && { panel: 'review' }), ...(panel && { panel: 'form' }) };
      entries.set(name, { info, execute, review, panel });
    };
    const extensions = [...(this.#policy.commands?.(session) ?? [])];
    if (this.#extensions) extensions.push(...this.#extensions.panels.values());
    if (capabilities.sideQuery?.ask) extensions.push(this.#side ??= sideConversation(capabilities.sideQuery));
    // The protocol takes precedence over extensions, including future native aliases.
    for (const rows of [commands, extensions]) {
      for (const row of rows) add(row, nameOf(row.name));
      for (const row of rows) {
        const target = nameOf(row.name);
        if (entries.get(target)?.execute !== row.execute) continue;
        for (const alias of row.aliases ?? []) add(row, nameOf(alias), target);
      }
    }
    this.#entries = entries;
    return this.list();
  }

  list() { return Array.from(this.#entries.values(), item => item.info); }

  update(event) {
    if (event.type !== 'commands.changed' || event.parentCallId) return event;
    ++this.#revision;
    this.#loading = undefined;
    return { ...event, commands: this.#install(event.commands) };
  }

  discover(refresh = false) {
    if (!refresh && this.#ready) return Promise.resolve(this.list());
    if (this.#loading) return this.#loading;
    const task = this.#read(refresh).finally(() => {
      if (this.#loading === task) this.#loading = undefined;
    });
    this.#loading = task;
    return task;
  }

  async #read(refresh) {
    const revision = ++this.#revision;
    const { commands } = this.#live.session.capabilities;
    let rows;
    try {
      rows = commands ? await (refresh && commands.refresh ? commands.refresh() : commands.list()) : [];
    } catch (error) {
      if (revision !== this.#revision) return this.list();
      if (!this.#ready) {
        this.#install([]);
        this.#ready = false;
      }
      throw error;
    }
    if (revision !== this.#revision) return this.list();
    const previous = this.list();
    const result = this.#install(rows);
    if (refresh && !isDeepStrictEqual(previous, result)) this.#publish({ type: 'commands.changed', commands: result });
    return result;
  }

  accepts(name) {
    const row = this.#entries.get(name);
    return row && !row.execute && !row.review && !row.panel && !row.info.aliasOf && row.info.enabled !== false;
  }

  panel(message) {
    const entry = this.#entries.get(message.command);
    return this.#panels.request(message, entry?.info.enabled !== false && entry?.panel);
  }

  async review(message) {
    if (!this.#ready) await this.discover();
    const entry = this.#entries.get(message.command);
    if (!entry?.review || entry.info.enabled === false) throw new AgentError('unsupported', 'Review is unavailable.');
    return this.#reviews.request(entry.review, message);
  }

  async dispatch(input) {
    const match = slash.exec(input.text.trim());
    if (!match) return;
    const name = match[1].replace(/^agent:/, '');
    if (!this.#ready) {
      try { await this.discover(); }
      catch (error) { if (!this.#entries.has(name)) throw error; }
    }
    const entry = this.#entries.get(name);
    if (!entry || name.startsWith('$')) return rejected('unknown-command', 'Unknown agent command /' + name + '. Refresh the command list or enter a message without the leading slash.');
    const { info, execute } = entry;
    if (info.enabled === false) return rejected('command-disabled', info.disabledReason || 'This command is not available.');
    const command = info.aliasOf ?? name;
    const args = match[2] ?? '';
    if (entry.panel) {
      if (input.images?.length) return rejected('command-input', 'This command does not accept attachments.');
      return { accepted: true, command: true, panel: this.#panels.open(name, entry.panel, args) };
    }
    if (entry.review) {
      if (input.images?.length || (args && !/^[1-9]\d*$/.test(args))) return rejected('command-input', 'Choose an artifact by number.');
      return { accepted: true, command: true, review: { command: name, instanceId: this.#live.instanceId,
        ...(args && { number: Number(args) }) } };
    }
    if (!execute) {
      const raw = input.text.trimStart();
      input.text = '/' + command + raw.slice(match[1].length + 1);
      input.nativeCommand = command;
      return;
    }
    if (input.images?.length) return rejected('command-input', 'This command does not accept attachments.');
    if (this.#pending.has(command)) return rejected('command-busy', 'This command is already running.');
    const controller = new AbortController();
    this.#pending.set(command, controller);
    const id = input.clientMessageId;
    const finish = (text, error = false) => {
      if (controller.signal.aborted) return;
      this.#pending.delete(command);
      this.#publish({ type: 'command.result', id, name, text, error, time: Date.now() });
    };
    this.#publish({ type: 'command.started', id, name, time: Date.now() });
    void Promise.resolve().then(() => execute(args, controller.signal)).then(
      text => finish(text), error => finish(String(error.message ?? error), true));
    return { accepted: true, command: true };
  }
}
