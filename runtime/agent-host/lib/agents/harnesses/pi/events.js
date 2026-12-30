import { createHash, randomUUID } from 'node:crypto';

function blocks(content) {
  if (typeof content === 'string') return [{ type: 'text', text: content }];
  return (content ?? []).flatMap(b => b.type === 'text' ? [{ type: 'text', text: b.text }]
    : b.type === 'thinking' ? [{ type: 'reasoning', text: b.thinking }] : []);
}

function images(content) {
  if (!Array.isArray(content)) return;
  const refs = content.filter(b => b.type === 'image' && b.data).map(b => ({
    id: createHash('sha256').update(b.data).digest('base64url'), mediaType: b.mimeType, read: async () => Buffer.from(b.data, 'base64'),
  }));
  return refs.length ? refs : undefined;
}

export function piEvents(emit) {
  let turn = 0, seq = 0, index, step, attemptId, failure, live = false;
  const pending = [];
  function start(time) {
    live = true;
    failure = undefined;
    step = 0;
    emit({ type: 'turn.start', turn: ++turn, time, origin: 'user' });
  }
  function end(aborted) {
    if (!live) return;
    live = false;
    emit({ type: 'turn.end', turn, time: Date.now(), reason: aborted ? { kind: 'cancelled' } :
      failure ? { kind: 'error', message: failure } : { kind: 'completed' } });
  }
  function user(message, entry) {
    const time = message.timestamp, parts = blocks(message.content);
    const text = parts.map(p => p.text).join('');
    const index = pending.findIndex(p => p.text === text);
    const input = index < 0 ? undefined : pending.splice(index, 1)[0];
    if (entry || input?.placement === 'followup') end();
    if (!live) start(time);
    const id = entry ?? input?.clientMessageId ?? randomUUID();
    emit({ type: 'user.message', id, anchor: id, seq: ++seq, turn, time, text, blocks: parts,
      source: 'user', images: input?.images ?? images(message.content) });
  }
  function begin(time) {
    if (!live) start(time);
    index = 0;
    attemptId = randomUUID();
    emit({ type: 'assistant.attempt.start', attemptId, time, step: ++step, turn });
  }
  function assistant(message, entry) {
    if (!attemptId) begin(message.timestamp);
    const { usage, timestamp: time, content } = message;
    const parts = blocks(content);
    const result = { type:'assistant.message', attemptId, step, turn, seq: ++seq, time, canonical: true,
      anchor: entry ? 'entry:' + entry : 'time:' + time, blocks: parts, images: images(content),
      usage: usage && { input:usage.input, output:usage.output, cacheRead:usage.cacheRead, cacheWrite:usage.cacheWrite } };
    if (message.stopReason === 'error') failure = message.errorMessage || 'Pi request failed';
    else failure = undefined;
    emit(result, { type:'assistant.attempt.end', attemptId, time, outcome: 'committed' });
    attemptId = undefined;
  }
  const tool = (callId, name, args) => emit({ type:'tool.call', callId, name, turn, seq:++seq, argsJson:JSON.stringify(args) });
  const result = (callId, msg) => emit({ type:'tool.result', callId, turn, seq:++seq, isError:msg.isError,
    text: blocks(msg.content).map(p => p.text).join('\n'), images: images(msg.content) });
  return {
    pending,
    replay(entries) {
      for (const { id, type, message } of entries) {
        if (type === 'compaction') emit({ type:'compaction.end', ok:true });
        if (type !== 'message') continue;
        if (message.role === 'user') user(message,id);
        if (message.role === 'assistant') {
          assistant(message,id);
          for (const part of message.content) if (part.type === 'toolCall') tool(part.id,part.name,part.arguments);
        }
        if (message.role === 'toolResult') result(message.toolCallId,message);
      }
      end();
    },
    receive(event) {
      const { message, assistantMessageEvent: delta } = event;
      switch (event.type) {
        case 'message_start':
          if (message.role === 'user') user(message);
          if (message.role === 'assistant') begin(message.timestamp);
          break;
        case 'message_update':
          if (delta?.type === 'thinking_delta' || delta?.type === 'text_delta')
            emit({ type:'assistant.delta', attemptId, index:index++, time:Date.now(),
              delta:{ kind:delta.type === 'text_delta' ? 'text' : 'reasoning', text:delta.delta } });
          break;
        case 'message_end':
          if (message.role === 'assistant') assistant(message);
          break;
        case 'tool_execution_start': tool(event.toolCallId,event.toolName,event.args); break;
        case 'tool_execution_end': result(event.toolCallId,{ ...event.result, isError:event.isError }); break;
        case 'agent_settled': end(event.aborted); pending.length = 0; break;
        case 'queue_update': {
          const items = pending.filter(p => p.placement !== 'turn').map(p =>
            ({ id:p.clientMessageId, text:p.text, placement:p.placement }));
          emit({ type:'pending.changed', items: items.filter(i => [...event.steering,...event.followUp].includes(i.text)) });
          break;
        }
        case 'auto_compaction_start': emit({type:'compaction.start',trigger:event.reason}); break;
        case 'auto_compaction_end': emit({type:'compaction.end',summary:event.result?.summary,
          ok:!event.aborted && !event.errorMessage, error:event.errorMessage}); break;
        case 'auto_retry_start': emit({type:'notice',level:'warning',text:event.errorMessage}); break;
      }
    },
  };
}
