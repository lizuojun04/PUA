import { permissionOf } from '../agents/asks.js';
import { cancel, grouped, option } from './ui.js';

const title = 'Queued question';
const layout = { detailDivider: true, detailMarkdown: true };
const drafts = new WeakMap();
export const wasOffered = event => drafts.has(event);

const label = (...fields) => fields.find(value => typeof value === 'string' && value.trim())?.trim();

export function pendingRequests(log) {
  let number = 0;
  return Array.from(log.pending, ([id, event]) => {
    const { request } = event;
    if (event.type === 'permission.request') {
      return { id, approval: true, title: label(request.title, request.toolName, request.displayName) || 'Permission request' };
    }
    const part = request?.questions?.[drafts.get(event)?.answers.length ?? 0] ?? event;
    number++;
    return { id, title: label(part.header, part.title, part.question, part.text, part.detail) || 'Question ' + number };
  });
}

function prompt(ui, detail, draft, secret, referenceRows) {
  return ui.prompt(title, secret ? '' : draft.text, {
    detail, ...layout, secret, referenceRows,
    ...(!secret && { keepDraft: true, onCancel: reply => { draft.text = reply.draft; } }),
  });
}

async function answerPart(ui, part, progress, draft, current) {
  const detail = [...new Set([progress, part.header, part.question, part.detail, part.link?.url ?? part.link])]
    .filter(Boolean).join('\n');
  const { picked, cursor } = draft;
  let custom;
  for (;;) {
    const rows = (part.options || []).map(o =>
      option((picked.has(o.label) ? '✓ ' : '') + o.label, o.label, o.description));
    const choices = grouped(
      picked.size ? [option('Submit selection', false)] : part.optional ? [option('Skip', false)] : [],
      rows,
      !rows.length || !part.hideCustomInput ? [option('Type an answer', null)] : [],
    );
    const choice = await ui.choose(title, choices, detail, { cursor, ...layout });
    if (choice === false) break;
    if (choice === null) {
      try {
        custom = await prompt(ui, detail, draft, !!part.secret, rows.map(({ label, detail }) => ({ label, detail })));
      } catch (error) {
        if (error !== cancel || !current()) throw error;
        continue;
      }
      break;
    }
    if (picked.has(choice)) picked.delete(choice);
    else picked.add(choice);
    if (!part.multiSelect) break;
  }
  return { id: part.id, selected: [...picked], custom };
}

export async function respond(app, id = app.log.pending.keys().next().value) {
  const { ui, log } = app;
  const event = log.pending.get(id);
  if (!event) throw Error(id === undefined ? 'No pending questions' : 'Request no longer pending');
  const current = () => app.log === log && log.pending.get(id) === event;
  const draft = drafts.get(event) ?? { answers: [] };
  drafts.set(event, draft);
  app.answering = id;
  try {
    if (event.type === 'permission.request') {
      const p = permissionOf(event.request);
      const decision = await ui.choose(
        p.title, p.options.map(o => option(o.label, { kind: o.kind, optionId: o.id })),
        p.text || JSON.stringify(event.request.input ?? {}), { detailDivider: true },
      );
      if (!current()) return;
      await app.call('permission', { requestId: id, decision });
    } else if (event.type === 'question.request') {
      const { questions } = event.request;
      const { answers } = draft;
      while (answers.length < questions.length) {
        const index = answers.length;
        const progress = questions.length > 1 && `Question ${index + 1} of ${questions.length}`;
        draft.part ??= { picked: new Set(), cursor: {} };
        const answer = await answerPart(ui, questions[index], progress, draft.part, current);
        if (!current()) return;
        answers.push(answer);
        draft.part = undefined;
      }
      await app.call('question', { requestId: id, answers: { answers } });
    } else {
      const text = await prompt(ui, event.question || event.text || event.title, draft, !!event.secret);
      if (!current()) return;
      await app.call('ask-answer', { ask: id, text });
    }
    if (current()) log.pending.delete(id);
  } finally {
    const questions = event.request?.questions;
    if (questions && (draft.answers.length === questions.length || questions.some(q => q.secret))) {
      drafts.set(event, { answers: [] });
    }
    app.answering = undefined;
  }
}
