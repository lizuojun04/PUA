import { cancel, option } from './ui.js';

function status(item) {
  const decision = item.decision === 'approve' ? 'Approval sent' : item.decision === 'reject' ? 'Rejection sent'
    : item.requested ? 'Review requested' : 'Available';
  return item.comments ? decision + ' · Comments ' + item.comments : decision;
}

const labels = { approve: 'Approve', reject: 'Reject', comment: 'Comment' };

async function send(ui, call, item, action) {
  const title = labels[action] + ' · ' + item.id;
  const detail = action === 'comment' && item.commentMessage
    ? 'Send a comment as a new message. This does not change approval.'
    : 'Submit this review directly to the agent’s review service.';
  let comment = '';
  let edit = action === 'comment';
  for (;;) {
    if (edit) {
      comment = await ui.prompt(title, comment, { detail, detailDivider: true });
      if (!comment && action === 'comment') continue;
    }
    const choice = await ui.choose(title, [
      option('Cancel', 'cancel'),
      option(comment ? 'Edit comment' : 'Add comment', 'edit'),
      option('Send ' + (action === 'approve' ? 'approval' : action === 'reject' ? 'rejection' : 'comment'), 'send'),
    ], [detail, comment].filter(Boolean).join('\n\n'));
    if (choice === 'cancel') throw cancel;
    edit = choice === 'edit';
    if (!edit) {
      await call({ action, artifact: item.id, revision: item.revision, comment });
      ui.notice('Review sent · ' + item.id);
      return;
    }
  }
}

export async function reviewArtifacts(app, ticket) {
  const { ui, link, key } = app;
  const call = request => link.call({ op: 'review', key, ...ticket, ...request });
  let selected, number = ticket.number;
  let list = !number;
  for (;;) {
    const { items } = await call({ action: 'list' });
    if (number && items.length && !items[number - 1]) throw Error('Choose an artifact number from 1 to ' + items.length + '.');
    if (!items.length) {
      const result = await ui.ask({ title: 'Artifact review', review: 'empty',
        view: { kind: 'markdown', text: 'No artifacts in this session.' } });
      if (result.step !== 'refresh') return;
      continue;
    }
    let index = number ? number - 1 : Math.max(0, items.findIndex(i => i.id === selected));
    number = undefined;
    if (list && items.length > 1) {
      index = await ui.choose('Artifact review · ' + items.length,
        items.map((item, i) => option(item.id, i, status(item))), '', { selected: index, fullscreen: true });
    }
    list = false;
    selected = items[index].id;
    const { item } = await call({ action: 'read', artifact: selected });
    const view = item.image ? { kind: 'image', text: item.image } : { kind: 'markdown',
      text: item.text ?? [item.summary, item.path ? 'File on Host · ' + item.path : null].filter(Boolean).join('\n\n') };
    const { step } = await ui.ask({
      title: 'Artifact review · ' + (index + 1) + '/' + items.length + ' · ' + status(item) + ' · ' + item.id,
      review: item.canDecide && !item.decision ? (item.canComment ? 'open' : 'decide')
        : item.canComment ? 'sent' : 'read', view,
    });
    if (step === 'list') list = true;
    else if (step === 'next' || step === 'previous') {
      selected = items[(index + (step === 'next' ? 1 : -1) + items.length) % items.length].id;
    } else if (labels[step]) {
      try { return await send(ui, call, item, step); }
      catch (e) {
        if (e !== cancel) throw e;
      }
    }
  }
}
