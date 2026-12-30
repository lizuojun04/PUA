import { action, input, panel, select, text } from '../../session-panels.js';
import { promptText } from './messages.js';

function show(item, hit) {
  const label = (item.id === hit.itemId ? 'Match · ' : '') + item.type;
  if (item.type === 'userMessage') return text(label, promptText(item.content));
  if (item.type === 'agentMessage' && item.moderation?.display?.mode &&
    item.moderation.display.mode !== 'show') return text(label, 'Unavailable');
  if (['agentMessage', 'plan'].includes(item.type)) return { type: 'markdown', label, text: item.text };
  return text(label, item.id === hit.itemId ? hit.snippet : item.command ?? item.tool ?? item.id);
}

export function search(api) {
  const title = 'Search saved conversations';
  async function list({ threadId, searchTerm, cursor }) {
    const page = threadId ? await api.call('thread/searchOccurrences', { threadId, searchTerm, cursor })
      : await api.call('thread/search', { searchTerm, cursor });
    const entries = new Map(page.data.map((r, i) => [
      (i + 1) + ' · ' + (threadId ? r.snippet : r.thread.name || r.thread.id).replace(/\s+/g, ' ').slice(0,120), r]));
    return { title, components: [{ type: 'table', columns: [threadId ? 'Turn' : 'Session', 'Match'],
      rows: page.data.map(r => [threadId ? r.turnId : r.thread.name || r.thread.id, r.snippet]) },
      ...(entries.size ? [select('item', 'Result', [...entries.keys()])] : [])],
      state: { entries, threadId, searchTerm, cursor, next: page.nextCursor },
      actions: [...(entries.size ? [action('view', threadId ? 'Open matched turn' : 'Find in conversation')] : []),
        ...(page.nextCursor ? [action('next', 'Next page')] : [])] };
  }
  return panel('search', title, ({ args }) => ({ title, components: [input('query', 'Search text', args)],
    actions: [action('all', 'All conversations'), action('here', 'Current conversation')] }),
  async ({ action: id, values, state }) => {
    if (id === 'back') return list(state);
    if (id === 'next') return list({ ...state, cursor: state.next });
    if (id !== 'view') return list({ threadId: id === 'here' ? api.threadId : undefined, searchTerm: values.query });
    const hit = state.entries.get(values.item);
    if (!state.threadId) return list({ threadId: hit.thread.id, searchTerm: state.searchTerm });
    const page = await api.call('thread/turns/list', { threadId: state.threadId, cursor: hit.turnCursor,
      limit: 1, sortDirection: 'desc', itemsView: 'full' });
    const turn = page.data.find(row => row.id === hit.turnId);
    const items = turn?.items ?? [];
    const match = items.find(item => item.id === hit.itemId);
    return { title: 'Saved turn · ' + hit.turnId, state,
      components: match ? [show(match, hit), ...items.filter(i => i !== match).map(i => show(i, hit))]
        : [text('History', 'The saved match changed or is no longer available.')],
      actions: [action('back', 'Back to results')] };
  });
}
