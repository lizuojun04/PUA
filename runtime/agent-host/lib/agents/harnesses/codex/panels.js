import { randomUUID } from 'node:crypto';
import { action, done, input, panel, resourcePanel, select, text } from '../../session-panels.js';
import { promptText } from './messages.js';

const table = (columns, rows) => ({ type: 'table', columns, rows });
const nextPage = cursor => cursor ? [action('next', 'Next page')] : [];

function search(api) {
  const title = 'Search saved conversations';
  const open = ({ args }) => ({ title, components: [input('query', 'Search text', args)],
    actions: [action('all', 'All conversations'), action('here', 'Current conversation')] });
  return panel('search', title, open, async ({ action: id, values, state }) => {
    const { here, searchTerm, cursor } = id === 'next' ? state : { here: id === 'here', searchTerm: values.query };
    const page = here ? await api.call('thread/searchOccurrences', { threadId: api.threadId, searchTerm, cursor })
      : await api.call('thread/search', { searchTerm, cursor });
    return { title, components: [table([here ? 'Turn' : 'Session', 'Match'],
      page.data.map(r => [here ? r.turnId : r.thread.name || r.thread.id, r.snippet]))],
      state: { here, searchTerm, cursor: page.nextCursor }, actions: nextPage(page.nextCursor) };
  });
}

function sections(api) {
  const title = 'Conversation sections';
  async function list(cursor) {
    const { data, nextCursor } = await api.call('threadSection/list', { cursor });
    const names = new Map(data.map(s => [s.name + ' · ' + s.id, s]));
    return { title, state: { names, nextCursor }, components: names.size ? [select('section', 'Section', [...names.keys()])] : [],
      actions: [action('create', 'New section'), ...(names.size ? [
        action('move', 'Move this conversation here', 'Change the section of this conversation?'),
        action('rename', 'Rename section'), action('delete', 'Delete section', 'Delete the selected section?'),
      ] : []), action('detach', 'Remove conversation from its section', 'Remove from section?'), ...nextPage(nextCursor)] };
  }
  return panel('sections', title, () => list(), async ({ action: id, state, values }) => {
    if (id === 'next') return list(state.nextCursor);
    const selected = state.names?.get(values.section);
    if (id === 'create' || id === 'rename') {
      const entry = id === 'rename' ? selected : null;
      return { title, state: { id: entry?.id }, components: [input('name', 'Section name', entry?.name)],
        actions: [action('save', 'Save')] };
    }
    try {
      if (id === 'save') {
        if (state.id) await api.call('threadSection/update', { sectionId: state.id, name: values.name });
        else await api.call('threadSection/create', { name: values.name });
      } else if (id === 'delete') await api.call('threadSection/delete', { sectionId: selected.id });
      else await api.call('thread/section/move', { threadId: api.threadId, sectionId: id === 'move' ? selected.id : null });
    } catch (error) {
      if (error.code === -32602 && /built-in pinned section/i.test(error.message))
        return done('The built-in Pinned section cannot be renamed or deleted.');
      throw error;
    }
    return list();
  });
}

function attachments(api) {
  const title = 'Native thread attachments';
  async function list(cursor) {
    const { data, nextCursor } = await api.call('thread/attachment/list', { threadId: api.threadId, cursor });
    const entries = new Map(data.map(item => [item.attachmentType + ' · ' + item.identityKey, item]));
    return { title, state: { entries, nextCursor },
      components: entries.size ? [select('item', 'Attachment', [...entries.keys()])] : [text('Attachments', 'None')],
      actions: [action('new', 'Add structured attachment'), ...(entries.size ? [
        action('view', 'Read payload'), action('remove', 'Remove', 'Remove this attachment from the thread?'),
      ] : []), ...nextPage(nextCursor)] };
  }
  return panel('thread-attachments', title, () => list(), async ({ action: id, state, values }) => {
    if (id === 'next') return list(state.nextCursor);
    if (id === 'new') return { title, components: [input('type', 'Attachment type'), input('identity', 'Identity key'),
      input('payload', 'JSON payload')], actions: [action('add', 'Add', 'Save this payload to the thread?')] };
    if (id === 'add') {
      let payload;
      try { payload = JSON.parse(values.payload); } catch { return done('Invalid JSON payload.'); }
      try {
        const { outcome } = await api.call('thread/attachment/add', {
          threadId: api.threadId, attachmentType: values.type, identityKey: values.identity, payload,
        });
        if (outcome === 'existing') return done('This attachment already exists. Its payload was not replaced.');
      } catch (error) {
        if (error.code === -32602 && /thread not found/i.test(error.message))
          return done('The server cannot find a saved conversation. Send a message first or reopen a saved session.');
        throw error;
      }
    } else {
      const { payload, attachmentType, identityKey } = state.entries.get(values.item);
      if (id === 'view') return { title, components: [text(values.item, JSON.stringify(payload, null, 2))] };
      await api.call('thread/attachment/remove', { threadId: api.threadId, attachmentType, identityKey });
    }
    return list();
  });
}

function memory(api) {
  const title = 'Thread memory';
  const open = async () => {
    const [report, summary] = await Promise.all([
      api.call('memory/status', {}), api.call('thread/memory/read', { threadId: api.threadId }),
    ]);
    return { title, components: [text('Consolidated conversations', String(report.v2ConsolidatedThreads)),
      text('Thread summary', summary.summary || 'No summary')], actions: [
      action('enabled', 'Enable', 'Enable memory for this thread?'),
      action('disabled', 'Disable', 'Disable memory for this thread?'),
    ] };
  };
  return panel('memory', title, open, async ({ action: mode }) => {
    await api.call('thread/memoryMode/set', { threadId: api.threadId, mode });
    return done('Thread memory ' + mode);
  });
}

function queue(api, idle) {
  const title = 'App Server queue';
  const list = async () => {
    const entries = new Map();
    let cursor;
    do {
      const page = await api.call('thread/queue/list', { threadId: api.threadId, cursor });
      for (const row of page.data) entries.set(entries.size + 1 + ' · ' + promptText(row.input).slice(0, 100), row);
      cursor = page.nextCursor;
    } while (cursor);
    return { title, state: entries, components: [text('Scope', 'The server can start a submission immediately when idle. Ctrl+S uses a separate queue.'),
      ...(entries.size ? [select('item', 'Message', [...entries.keys()])] : [])],
      actions: [action('new', 'New message'), action('refresh', 'Refresh'), ...(entries.size ? [
        action('edit', 'Edit text'), action('front', 'Move to front'), action('start', 'Start turn', 'Run this message?'),
        action('delete', 'Delete', 'Delete this queued message?'),
      ] : [])] };
  };
  return panel('server-queue', title, list, async ({ action: id, state, values }) => {
    if (id === 'refresh') return list();
    const threadId = api.threadId;
    if (id === 'save') {
      const input = [{ type: 'text', text: values.body, text_elements: [] }];
      if (state.id) await api.call('thread/queue/update', { threadId, queuedSubmissionId: state.id, input,
        responsesapiClientMetadata: state.responsesapiClientMetadata });
      else {
        const { queuedSubmission } = await api.call('thread/queue/add', { threadId, clientUserMessageId: randomUUID(), input });
        const page = await list();
        if (![...page.state.values()].some(r => r.id === queuedSubmission.id))
          return done('Accepted by the server and no longer waiting in the queue.');
        return page;
      }
      return list();
    }
    const row = state.get(values.item);
    if (id === 'new' || id === 'edit') {
      if (id === 'edit' && (row.input.length !== 1 || row.input[0].type !== 'text' || row.input[0].text_elements?.length))
        return done('Edit this structured message in the native client to preserve its attachments and mentions.');
      const edit = id === 'edit' ? row : {};
      return { title, state: edit, components: [input('body', 'Message', edit.input?.[0]?.text)],
        actions: [edit.id ? action('save', 'Save changes') : action('save', 'Submit to server queue', 'This may start a turn immediately. Submit?')] };
    }
    const queuedSubmissionId = row.id;
    if (id === 'start') {
      if (!idle()) return done('Wait for the current turn and local queue to finish.');
      await api.call('thread/queue/start', { threadId, queuedSubmissionId });
      return done('Started');
    }
    if (id === 'front') {
      const rest = [...state.values()].map(v => v.id).filter(k => k !== queuedSubmissionId);
      await api.call('thread/queue/reorder', { threadId, queuedSubmissionIds: [queuedSubmissionId, ...rest] });
    }
    if (id === 'delete') {
      const result = await api.call('thread/queue/delete', { threadId, queuedSubmissionId });
      if (!result.deleted) return done('Message is no longer queued.');
    }
    return list();
  });
}

export function panels(api, { idle, refresh, history }) {
  if (!api.call || !api.version) return [];
  const [major, minor] = api.version.split('.').map(Number);
  if (major === 0 && minor < 177) return [];
  const title = 'MCP authorization';
  return [
    resourcePanel((server, uri) => api.call('mcpServer/resource/read', { threadId: api.threadId, server, uri })),
    panel('mcp-login', title, () => ({ title, components: [input('name', 'Server')],
      actions: [action('login', 'Request sign-in link')] }), async ({ values }) => {
      const login = await api.call('mcpServer/oauth/login', { threadId: api.threadId, name: values.name });
      return { title, components: [text('Open in your browser', login.authorizationUrl)] };
    }),
    ...(api.revert ? [revertPanel(api, idle, history)] : []),
    skills(api, refresh), ...catalogs(api), sections(api), attachments(api), search(api), memory(api), queue(api, idle),
  ];
}

function skills(api, refresh) {
  const title = 'Native skills';
  const list = async ({ cwd }) => {
    const { data } = await api.call('skills/list', { cwds: [cwd], forceReload: true });
    const entries = new Map();
    const components = [];
    for (const group of data) {
      for (const skill of group.skills)
        entries.set((skill.enabled ? 'On' : 'Off') + ' · ' + skill.name + ' · ' + skill.path, skill);
      for (const error of group.errors) components.push(text(error.path, error.message));
    }
    if (entries.size) components.unshift(select('item', 'Skill', [...entries.keys()]));
    else components.push(text('Skills','None'));
    return { title, components, state: entries, actions: [
      ...(entries.size ? [action('toggle', 'Toggle', 'Change this skill in the native configuration?')] : []),
      action('roots', 'Set extra search paths'),
    ] };
  };
  return panel('skills', title, list, async ctx => {
    if (ctx.action === 'roots') return { title, components: [
      text('Scope', 'Replace the extra roots for this App Server. Enter one absolute path per line, or leave empty to clear.'),
      { ...input('paths', 'Paths'), required: false },
    ], actions: [action('apply', 'Replace roots', 'Replace all extra skill paths for this server?')] };
    if (ctx.action === 'apply') {
      const extraRoots = ctx.values.paths.split('\n').map(s => s.trim()).filter(Boolean);
      if (extraRoots.some(p => !p.startsWith('/'))) return done('Absolute paths are required.');
      await api.call('skills/extraRoots/set', { extraRoots });
    } else {
      const skill = ctx.state.get(ctx.values.item);
      await api.call('skills/config/write', { path: skill.path, enabled: !skill.enabled });
    }
    await refresh();
    return list(ctx);
  });
}

function catalogs(api) {
  const apps = async cursor => {
    const { data, nextCursor } = await api.call('app/list', { threadId: api.threadId, cursor });
    return { title: 'Applications', components: [table(['Application','Access','Enabled'],
      data.map(app => [app.name, app.isAccessible ? 'Yes' : 'No', app.isEnabled ? 'Yes' : 'No']))],
      state: nextCursor, actions: nextPage(nextCursor) };
  };
  const resources = async cursor => {
    const { data, nextCursor } = await api.call('mcpServerStatus/list', { threadId: api.threadId, detail: 'full', cursor });
    const entries = new Map();
    const templates = [];
    for (const server of data) {
      for (const item of server.resources) entries.set(server.name + ' · ' + item.uri, { server: server.name, uri: item.uri });
      for (const item of server.resourceTemplates) templates.push([server.name, item.uriTemplate]);
    }
    return { title: 'MCP resources', components: [
      ...(entries.size ? [select('item', 'Resource', [...entries.keys()])] : [text('Resources','None')]),
      ...(templates.length ? [table(['Server','URI template'], templates)] : []),
    ], state: { entries, nextCursor }, actions: [...(entries.size ? [action('read','Read')] : []), ...nextPage(nextCursor)] };
  };
  return [
    panel('apps', 'Applications', () => apps(), ({ state }) => apps(state)),
    panel('resources', 'Browse MCP resources', () => resources(), async ({ state, action, values }) => {
      if (action === 'next') return resources(state.nextCursor);
      const { server, uri } = state.entries.get(values.item);
      return resourcePanel((server, uri) => api.call('mcpServer/resource/read', { threadId: api.threadId, server, uri }))
        .panel.action({ values: { server, uri } });
    }),
    panel('hooks', 'Configured hooks', async () => {
      const { data } = await api.call('hooks/list', { threadId: api.threadId });
      return { title: 'Hooks', components: data.flatMap(group => [
        table(['Event','Source','State'], group.hooks.map(h => [h.eventName, h.sourcePath, h.enabled ? h.trustStatus : 'Off'])),
        ...[...group.errors, ...group.warnings].map(v => text(group.cwd, v.message ?? String(v))),
      ]) };
    }),
  ];
}

function revertPanel(api, idle, history) {
  const title = 'Truncate saved conversation';
  return panel('revert', title, () => {
    const anchors = new Map();
    for (const e of history().reverse()) {
      if (e.type === 'user.message' && e.anchor && (!e.source || e.source === 'user'))
        anchors.set(anchors.size + 1 + ' · ' + e.text.replace(/\s+/g, ' ').slice(0,96), e.anchor);
    }
    if (!anchors.size) return { title, components: [text('History','No saved prompts in view.')] };
    return { title, state: anchors, components: [
      text('Scope','Removes the selected turn and everything after it from this thread. Workspace files stay unchanged.'),
      select('item','First turn to remove',[...anchors.keys()])],
      actions: [action('remove','Remove turns','Permanently truncate this conversation in place?')] };
  }, async ({ state, values }) => {
    if (!idle()) return done('Wait for the current turn and all pending work to finish.');
    await api.revert(state.get(values.item));
    return done('Conversation truncated.');
  });
}
