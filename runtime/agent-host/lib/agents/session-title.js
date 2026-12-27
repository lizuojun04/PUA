const titleTask = 'Write only a short single-line title for this conversation in the language of the first user request. Describe the main task, without quotes or Markdown.';

function concise(text) {
  return Array.from(text.trim().split(/\r?\n/, 1)[0].replace(/^[#*>\s]+/, '').replace(/\s+/g, ' ')).slice(0, 80).join('');
}

// A title inferred by the Host is a fallback. A late native title or a manual
// rename always wins, including while the isolated query or disk write runs.
export class SessionTitle {
  #controller;
  #attempted = false;
  #live;
  #library;
  #publish;
  #onError;

  constructor(live, library, publish, onError) {
    this.#live = live;
    this.#library = library;
    this.#publish = publish;
    this.#onError = onError;
  }

  observe(event, replay = false) {
    const live = this.#live;
    if (event.parentCallId) return;
    if (event.type === 'user.message' && (event.source ?? 'user') === 'user' && !live.firstInput) {
      const text = event.text ?? event.blocks?.find(b => b.type === 'text')?.text;
      if (text && !/^\s*\/[^/\s]+(?:\s|$)/u.test(text)) live.firstInput = concise(text);
    }
    if ((event.type === 'session.ready' || event.type === 'session.title') && event.title !== undefined) {
      live.title = event.title;
      live.titleSource = event.source ?? 'native';
      if (live.title) this.close();
      // Some adapters only emit a title while attached and list a prompt on resume.
      if (!replay && event.type === 'session.title' && !['generated', 'user'].includes(event.source)) {
        void this.#save(event.title).catch(this.#onError);
      }
    }
  }

  close() { this.#controller?.abort(); }

  #save(title, signal) {
    return this.#library.update(this.#live.key, row =>
      row.title || signal?.aborted ? row : { ...row, suggestedTitle: title });
  }

  async complete() {
    const live = this.#live;
    if (this.#attempted || !live.created || live.title || !live.firstInput) return;
    this.#attempted = true;
    this.#controller = new AbortController();
    const { signal } = this.#controller;
    const { sideQuery, generateTitle } = live.session.capabilities;
    const fallback = live.firstInput.split(/[。！？]|[.!?]\s/u, 1)[0] || live.firstInput;
    let generated;
    try {
      if (generateTitle) generated = await generateTitle({ prompt: live.firstInput, signal });
      else if (sideQuery?.ask) generated = (await sideQuery.ask(titleTask, { signal })).answer;
    } catch {
      // Naming must not fail the completed turn.
    }
    if (signal.aborted || live.title) return;
    const title = generated && concise(generated) || fallback;
    const row = await this.#save(title, signal).catch(this.#onError);
    if (signal.aborted || !row || row.title || live.title) return;
    this.#publish({ type: 'session.title', source: 'generated', title });
  }
}
