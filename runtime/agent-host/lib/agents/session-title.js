function concise(text) {
  return Array.from(text.trim().split(/\r?\n/, 1)[0].replace(/^[#*>\s]+/, '').replace(/\s+/g, ' ')).slice(0, 80).join('');
}

export class SessionTitle {
  #live;
  #library;
  #onError;

  constructor(live, library, onError) {
    this.#live = live;
    this.#library = library;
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
      if (!replay && event.type === 'session.title' && !['generated', 'user'].includes(event.source)) {
        void this.#save(event.title).catch(this.#onError);
      }
    }
  }

  #save(title) {
    return this.#library.update(this.#live.key, row => ({ ...row, suggestedTitle: title }));
  }
}
