import { sessionManagement } from './management.js';
import { action, panel, select, text } from '../../session-panels.js';

export function controls(service, id, emit, whileIdle) {
  const path = '/session/' + encodeURIComponent(id);
  const request = (suffix, body, method, signal) => service.call(path + suffix, body,
    signal ? AbortSignal.any([signal, AbortSignal.timeout(30000)]) : AbortSignal.timeout(30000), method);
  const rename = async (title, child = id) => {
    const result = await service.call('/session/' + encodeURIComponent(child), {title}, AbortSignal.timeout(15000), 'PATCH');
    if (result.id !== child || result.title !== title) throw new Error('OpenCode did not save the new title');
  };
  async function fork(anchor, title) {
    const messages = await request('/message');
    const index = messages.findIndex(({info}) => info.id === anchor && info.role === 'assistant');
    if (index < 0) throw new Error('OpenCode could not locate this reply. Reload the session first.');
    const next = messages[index+1]?.info;
    const child = await request('/fork', next ? {messageID:next.id} : {});
    if (!child.id || child.id === id) throw new Error('OpenCode did not return a new session');
    if (title) {
      try { await rename(title, child.id); }
      catch (error) { emit([{type:'notice',level:'warning',text:'Branch created. ' + error.message}]); }
    }
    return {sessionId:child.id};
  }
  return {
    native: { providers: service.call, management: sessionManagement(service, request, id, whileIdle),
      inspect:(suffix, signal) => request(suffix, undefined, 'GET', signal) },
    rename: { rename }, fork: { fork },
    async archiveSession(archived) {
      const result = await request('',{time:{archived:archived ? Date.now() : 0}}, 'PATCH');
      if (result.id !== id || !!result.time.archived !== archived) throw new Error('OpenCode did not change archive status');
    },
    async deleteSession() {
      if (await request('', undefined, 'DELETE') !== true) throw new Error('OpenCode did not delete this session');
    },
  };
}

export function workPanel(inspect) {
  const title = 'OpenCode · Workspace';
  async function open({signal}) {
    const [todos,children,changes] = await Promise.all(['/todo','/children','/diff'].map(path => inspect(path,signal)));
    const files = new Map(changes.filter(row => row.file).map(row => [row.file,row]));
    const components = [];
    if (todos.length) components.push({ type:'table', columns:['Task','Status','Priority'],
      rows:todos.map(t => [t.content, t.status, t.priority]) });
    if (children.length) components.push({ type:'table', columns:['Child session','ID'],
      rows:children.map(c => [c.title,c.id]) });
    if (files.size) components.push({type:'table', columns:['File','Added','Removed'],
      rows:[...files.values()].map(c => [c.file,String(c.additions),String(c.deletions)])},
      select('file','View changes',[...files.keys()]));
    if (!components.length) components.push(text('Session','No tasks, child sessions or file changes.'));
    return {title,state:files,components,actions:[action('refresh','Refresh'),
      ...(files.size ? [action('inspect','Show changes')] : [])]};
  }
  return panel('work',title,open, args => {
    if (args.action !== 'inspect') return open(args);
    const change = args.state.get(args.values.file);
    return {title:change.file, components:[text('Patch',change.patch || 'OpenCode returned only change counts.')],
      actions:[action('refresh','Back')]};
  });
}
