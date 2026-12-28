import { randomUUID } from 'node:crypto';

export const policy = {
  commands: () => [{ name: 'about-count', execute: () => 'Local Count measures UTF-8 bytes and Unicode code points.' }],
};

export function create({ id, name }) {
  return {
    id, descriptor: { label: name },
    detect: async () => ({ installed: true }),
    async open({ cwd, kind }) {
      if (kind !== 'create') throw Error('Local Count has no saved history');
      const listeners = new Set();
      let turn = 0;
      return {
        ref: { backendId: id, sessionId: randomUUID() }, cwd, status: 'idle', capabilities: {},
        history: async () => [],
        subscribe(listener) {
          listeners.add(listener);
          return () => listeners.delete(listener);
        },
        async submit({ text, clientMessageId, images }) {
          if (images?.length) return { accepted: false, dropped: true, reason: 'Text only' };
          turn++;
          const report = ['```metrics', 'Bytes=' + Buffer.byteLength(text), 'Code points=' + [...text].length, '```'].join('\n');
          const batch = [
            { type: 'turn.start', turn, origin: 'user', userMessageId: clientMessageId },
            { type: 'user.message', turn, source: 'user', text, id: clientMessageId },
            { type: 'assistant.message', turn, attemptId: String(turn), canonical: true, blocks: [{ type: 'text', text: report }] },
            { type: 'turn.end', turn, outcome: 'completed' },
            { type: 'session.status', status: 'idle' },
          ];
          for (const listener of listeners) listener(batch);
          return { accepted: true };
        },
        async dispose() { listeners.clear(); },
      };
    },
  };
}
