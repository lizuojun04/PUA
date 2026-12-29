import { randomUUID } from 'node:crypto';
import { AgentError } from './errors.js';

const stale = () => new AgentError('review-stale', 'The review has changed. Refresh before sending.');

export class ArtifactReview {
  #sending = false;
  constructor(live, library, submit, publish) {
    this.live = live;
    this.library = library;
    this.submit = submit;
    this.publish = publish;
  }

  get busy() { return this.#sending; }

  async request(provider, { instanceId, action, artifact, revision, comment = '' }) {
    const live = this.live;
    if (instanceId !== live.instanceId) throw stale();
    const describe = item => {
      const record = this.library.get(live.key)?.reviews?.[item.id];
      const state = record?.version === item.version ? record : {};
      return { ...item, canDecide: typeof provider.decide === 'function',
        canComment: typeof provider.comment === 'function' || typeof provider.feedback === 'function',
        commentMessage: !provider.comment && !!provider.feedback,
        decision: item.decision ?? state.decision, comments: item.comments ?? state.comments ?? 0,
        revision: state.revision ?? item.version };
    };
    if (action === 'list') return { items: (await provider.list()).map(describe) };
    if (!artifact) throw new AgentError('bad-request', 'Choose an artifact.');
    if (action === 'read') return { item: describe(await provider.read(artifact)) };
    if (!['approve', 'reject', 'comment'].includes(action) || typeof comment !== 'string' ||
        (action === 'comment' && !comment.trim())) throw new AgentError('bad-request', 'Invalid review action or empty comment.');
    if (this.#sending) throw new AgentError('review-busy', 'A review is being sent.');
    this.#sending = true;
    try {
      const item = describe(await provider.read(artifact));
      if (item.revision !== revision || (item.decision && action !== 'comment')) throw stale();
      const id = randomUUID();
      const note = comment.trim();
      const commenting = action === 'comment';
      if (commenting ? !item.canComment : !item.canDecide) throw new AgentError('unsupported', 'Review action unavailable');
      const result = !commenting ? await provider.decide(item, action, note)
        : provider.comment ? await provider.comment(item, note)
        : await this.submit({ clientMessageId: id, text: provider.feedback(item, action, note) });
      if (!result?.accepted || (!commenting && result.decision !== action))
        throw new AgentError('review-refused', result?.reason ?? 'The review was not confirmed.');
      const receipt = { version: item.version, revision: id,
        decision: commenting ? item.decision : result.decision, comments: item.comments + Number(!!comment.trim()) };
      try {
        await this.library.update(live.key, row => ({ ...row, reviews: { ...row.reviews, [item.id]: receipt } }));
      } catch {
        throw new AgentError('review-unsaved', 'Review sent, but the Host could not save the receipt. Check the conversation.');
      }
      this.publish({ type: 'review.changed', artifact, time: Date.now() });
      return { accepted: true };
    } finally { this.#sending = false; }
  }
}
