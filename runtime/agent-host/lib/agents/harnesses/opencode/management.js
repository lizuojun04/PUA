import { action, done, panel, select, text } from '../../session-panels.js';

export function sessionManagement(service, request, id, whileIdle) {
  async function snapshot(signal) {
    const info = await request('',undefined,'GET',signal);
    if (info.id !== id) throw new Error('OpenCode returned a different session');
    const share = info.share?.url;
    const revert = info.revert?.messageID;
    return { title:info.title, share, revert, revision:JSON.stringify([info.time.updated,share,revert]) };
  }
  async function read(signal) {
    const get = path => service.call(path,undefined,AbortSignal.any([signal,AbortSignal.timeout(15000)]));
    const [session,{paths},config] = await Promise.all([snapshot(signal),get('/doc'),get('/config')]);
    const route = suffix => paths['/session/{sessionID}/' + suffix];
    return { ...session, canShare:session.share ? !!route('share')?.delete :
      !!route('share')?.post && config.share !== 'disabled',
      canRevert:!!route('revert')?.post && !!route('unrevert')?.post };
  }
  async function prompts(signal) {
    const messages = await request('/message', undefined, 'GET',signal);
    const choices = new Map();
    for (const {info,parts} of messages) {
      if (info.role !== 'user') continue;
      const label = parts.find(part => part.type === 'text' && !part.synthetic)?.text ?? info.id;
      choices.set((choices.size + 1) + ' · ' + label.replace(/\s+/g,' ').slice(0,100), info.id);
    }
    return choices;
  }
  function apply(signal, previous, operation, messageID) {
    return whileIdle(async () => {
      const current = await snapshot(signal);
      if (current.revision !== previous.revision) throw new Error('Session changed. Refresh before making changes.');
      const removing = operation === 'unshare';
      const result = await request(removing ? '/share' : '/' + operation,
        removing ? undefined : messageID ? {messageID} : {}, removing ? 'DELETE' : 'POST',signal);
      const saved = result.id === id && {
        share:!!result.share?.url, unshare:!result.share?.url,
        revert:result.revert?.messageID === messageID, unrevert:!result.revert,
      }[operation];
      if (!saved) throw new Error('OpenCode did not confirm this change. Refresh to check the current state.');
      return result;
    });
  }
  return {read,prompts,apply};
}

export function managementPanel(api, {idle}) {
  const title = 'OpenCode · Session';
  async function open({signal}) {
    const state = await api.read(signal);
    const components = [text('Session',state.title),text('Shared link',state.share || 'Not shared')];
    const actions = [action('refresh','Refresh')];
    if (state.revert) components.push(text('Undo point',state.revert),
      text('History','ACP still shows the original messages. Redo before sending another prompt to restore them.'));
    if (state.canRevert) actions.push(state.revert
      ? action('unrevert','Redo','Restore the reverted messages and workspace changes?')
      : action('choose','Undo from a message'));
    if (state.canShare) actions.push(state.share
      ? action('unshare','Stop sharing','Disable this shared link?')
      : action('share','Share session','Publish the conversation and its contents through OpenCode? Anyone with the link may read it.'));
    return {title,components,actions,state};
  }
  return panel('session','OpenCode undo, redo and shared links',open,async ({action:id,signal,state,values}) => {
    if (id === 'refresh') return open({signal});
    if (!idle()) return done('Wait for active work to finish.');
    if (id === 'choose') {
      const choices = await api.prompts(signal);
      if (!choices.size) return done('No user messages to undo.');
      return { title, state:{...state,choices}, components:[
        select('prompt','Undo starting at',[...choices.keys()].reverse()),
        text('Scope','OpenCode can restore files from snapshots. Commands and external effects remain.'),
      ], actions:[action('refresh','Back'),
        action('revert','Undo','Undo the selected message and all later work? Workspace files may change.')] };
    }
    const result = await api.apply(signal,state,id,state.choices?.get(values.prompt));
    if (id === 'share') return {title,components:[text('Shared link',result.share.url)],actions:[action('refresh','Back')]};
    return done({unshare:'Sharing disabled.',unrevert:'OpenCode restored the session.',
      revert:'OpenCode applied undo. ACP shows earlier history. Redo in /pua/session before the next prompt.'}[id]);
  });
}
