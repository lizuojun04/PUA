import { AgentError } from './hub.js';

export function takeFrames(hub, { node, frames }) {
  const link = hub.node.links.get(node);
  if (!link) throw new AgentError('link-lost', 'this node is not linked');
  if (!Array.isArray(frames)) throw new AgentError('bad-request', 'frames must be an array');
  for (const frame of frames) link.receive(frame);
  return {};
}

export function watchFrames(hub, node, signals = []) {
  let frames = [], wake = () => {}, ended = false;
  const end = () => { ended = true; wake(); };
  const link = hub.node.link(node, frame => { frames.push(frame); wake(); });
  for (const signal of signals) signal?.addEventListener('abort', end, { once: true });
  ended ||= signals.some(signal => signal?.aborted);
  const batches = (async function* () {
    try {
      yield { v: 1, node: hub.node.id };
      while (!ended) {
        if (frames.length === 0) await new Promise(resolve => { wake = resolve; });
        else { const batch = frames; frames = []; yield { frames: batch }; }
      }
    } finally {
      for (const signal of signals) signal?.removeEventListener('abort', end);
      link.down();
    }
  })();
  return { [Symbol.asyncIterator]() { return this; }, next: () => batches.next(), return() { end(); return batches.return(); } };
}
