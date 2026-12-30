import { action, done, panel, select, text } from '../../session-panels.js';

export function panels({ rpc, widgets }) {
  if (!rpc) return [];
  const title = 'Pi · Session';
  const choice = (id,label,current,options) => ({
    ...select(id,label,options), value:current,
  });
  async function open() {
    const [state,stats] = await Promise.all([rpc('get_state'),rpc('get_session_stats')]);
    const { tokens,contextUsage } = stats;
    const modes = ['one-at-a-time','all'];
    return { title, state, components:[
      text('Session',state.sessionName || state.sessionId),
      {type:'table',columns:['User','Assistant','Tool calls','Tool results'],
        rows:[[stats.userMessages,stats.assistantMessages,stats.toolCalls,stats.toolResults].map(String)]},
      {type:'table',columns:['Input','Output','Cache read','Cache write'],
        rows:[[tokens.input,tokens.output,tokens.cacheRead,tokens.cacheWrite].map(String)]},
      ...(contextUsage?.tokens != null ? [text('Context',contextUsage.tokens+' / '+contextUsage.contextWindow)] : []),
      ...Array.from(widgets?.values() ?? [], item => text(item.label, item.text)),
      text('Pending messages',String(state.pendingMessageCount)),
      choice('steeringMode','Steering',state.steeringMode,modes),
      choice('followUpMode','Follow-up',state.followUpMode,modes),
      choice('autoCompact','Automatic compaction',state.autoCompactionEnabled ? 'On' : 'Off',['On','Off']),
    ], actions:[action('refresh','Refresh'),action('save','Save Pi settings','Apply these settings to Pi on this host?'),
      action('export','Export HTML','Export the conversation to an HTML file on this host?')] };
  }
  return [panel('session','Pi statistics, delivery settings and HTML export',open,async ({state,values,action:id}) => {
    if (id === 'refresh') return open();
    if (id === 'export') return done('Saved on host · ' + (await rpc('export_html')).path);
    const current = await rpc('get_state');
    if (['steeringMode','followUpMode','autoCompactionEnabled'].some(name => current[name] !== state[name]))
      return done('Settings changed. Reopen the panel before editing.');
    if (values.steeringMode !== state.steeringMode) await rpc('set_steering_mode',{mode:values.steeringMode});
    if (values.followUpMode !== state.followUpMode) await rpc('set_follow_up_mode',{mode:values.followUpMode});
    const enabled = values.autoCompact === 'On';
    if (enabled !== state.autoCompactionEnabled) await rpc('set_auto_compaction',{enabled});
    return open();
  })];
}
