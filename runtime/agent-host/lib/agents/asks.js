const TITLE = 200, TEXT = 4_000, HEAD = 60;
const LABELS = { 'allow-once': 'Allow', 'allow-always': 'Always allow', reject: 'Reject' };
const ABOUT = ['command', 'cmd', 'file_path', 'path', 'notebook_path', 'url', 'query', 'pattern'];

const clip = (text, max) => (text.length > max ? `${text.slice(0, max - 1)}…` : text);
const words = text => clip(text.trim().replace(/\s+/g, ' '), HEAD);
const string = value => (typeof value === 'string' && value.trim() ? value : undefined);

export class BadAnswer extends Error {}

export function aboutOf(argsJson) {
  let args; try { args = JSON.parse(argsJson); } catch { return undefined; }
  return ABOUT.map(name => string(args?.[name])).find(Boolean);
}

export function permissionOf(request) {
  const input = request.input ?? {}, about = string(request.command) ?? ABOUT.map(name => string(input[name])).find(Boolean) ?? string(request.blockedPath) ?? string(request.description) ?? string(request.reason);
  return {
    id: request.requestId,
    title: string(request.title) ?? string(request.displayName) ?? string(request.toolName) ?? 'Permission',
    text: about,
    options: (request.options ?? []).map(({ id, kind, label }) => ({ id, kind, label: string(label) ?? LABELS[kind] ?? kind })),
  };
}

export class Asks {
  #entries = new Map();
  #changed;

  constructor(changed = () => {}) {
    this.#changed = changed;
  }

  permission({ id, title, text, options }, parentCallId) {
    this.#entries.set(id, { id, parentCallId, permission: { title, text, options }, answers: [] });
    this.#changed();
  }

  question({ requestId, questions }, parentCallId) {
    if (!questions?.length || questions.some(part => part.secret === true || part.purpose === 'auth' || part.link)) return;
    this.#entries.set(requestId, { id: requestId, parentCallId, questions, answers: [] });
    this.#changed();
  }

  settle(id) {
    if (this.#entries.delete(id)) this.#changed();
  }

  clearParent() {
    for (const [id, entry] of this.#entries) if (!entry.parentCallId) this.settle(id);
  }

  clear() {
    if (this.#entries.size === 0) return;
    this.#entries.clear();
    this.#changed();
  }

  get size() {
    return this.#entries.size;
  }

  pending() {
    return [...this.#entries.values()].map(entry => [entry.id, entry.permission ? 'permission' : 'question']);
  }

  list() {
    return [...this.#entries.values()].map(entry => this.#ask(entry));
  }

  #ask(entry) {
    if (entry.permission) {
      const { title, text, options } = entry.permission;
      return { id: entry.id, kind: 'permission', title: clip(title, TITLE), ...(text ? { text: clip(text, TEXT) } : {}), options: options.map(({ id, label, kind }) => ({ id, label, kind })), free: false };
    }
    const part = entry.answers.length, question = entry.questions[part];
    const options = (question.options ?? []).map((option, index) => ({ id: String(index), label: String(option.label ?? ''), kind: 'choice' }));
    const text = [string(question.question), string(question.detail)].filter(Boolean).join('\n\n');
    return {
      id: entry.questions.length > 1 ? `${entry.id}#${part}` : entry.id, kind: 'question',
      title: clip(string(question.header) ?? words(question.question ?? ''), TITLE), ...(text ? { text: clip(text, TEXT) } : {}),
      options, free: question.hideCustomInput !== true || options.length === 0,
    };
  }

  answer(askId, { option, text } = {}) {
    const entry = [...this.#entries.values()].find(candidate => this.#ask(candidate).id === askId);
    if (!entry) return undefined;
    if (entry.permission) {
      const chosen = entry.permission.options.find(candidate => candidate.id === option);
      if (!chosen) throw new BadAnswer('option is not one this permission offers');
      this.#entries.delete(entry.id);
      this.#changed();
      return { id: entry.id, option: chosen, ...(chosen.kind === 'reject' && string(text) ? { text } : {}) };
    }
    const question = entry.questions[entry.answers.length], shown = this.#ask(entry);
    const picked = option === undefined ? undefined : shown.options.find(candidate => candidate.id === option);
    if (option !== undefined && !picked) throw new BadAnswer('option is not one this question offers');
    if (!picked && !string(text)) throw new BadAnswer('an option or text is required');
    if (string(text) && !shown.free) throw new BadAnswer('this question takes no words of your own');
    entry.answers.push({ ...(question.id === undefined ? {} : { id: question.id }), selected: picked ? [picked.label] : [], ...(string(text) ? { custom: text } : {}) });
    if (entry.answers.length < entry.questions.length) {
      this.#changed();
      return { id: entry.id };
    }
    this.#entries.delete(entry.id);
    this.#changed();
    return { id: entry.id, answers: entry.answers };
  }
}
