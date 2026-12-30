import { cleanAgentDiagnostic } from '../../diagnostics.js';
import { panel, text } from '../../session-panels.js';

export function voice(api, { idle }) {
  let active;
  const title = 'Realtime voice';
  const command = panel('voice', title, () => ({
    title, components: [text('Microphone', 'Stream microphone audio to this conversation until you close the panel. Your provider may charge for audio.')],
  }));
  command.panel.voice = async signal => {
    if (active || !idle()) throw new Error('Session busy');
    const threadId = api.threadId;
    const output = [];
    let ended, ready = false, closed = false, size = 0;
    const detach = api.watchRealtime((method, params) => {
      if (ended) return;
      if (method === 'thread/realtime/started') ready = true;
      if (method === 'thread/realtime/error') ended = cleanAgentDiagnostic(params.message) || 'Voice failed';
      if (method === 'thread/realtime/closed') {
        closed = true;
        ended = 'Voice session ended';
      }
      if (method !== 'thread/realtime/outputAudio/delta') return;
      const { data, numChannels, sampleRate } = params.audio;
      if (numChannels !== 1 || sampleRate !== 24000) {
        ended = 'Unsupported audio format';
        return;
      }
      size += data.length;
      if (size > 640000) ended = 'Playback fell behind';
      else output.push(data);
    });
    async function stop() {
      if (active !== stop) return;
      signal.removeEventListener('abort', stop);
      detach();
      ended ||= 'Voice session ended';
      try {
        if (!closed) await api.call('thread/realtime/stop', { threadId });
      } catch {
        // The server may already have disconnected.
      } finally { active = undefined; }
    }
    active = stop;
    try {
      await api.call('thread/realtime/start', { threadId, outputModality:'audio', transport:{ type:'websocket' } });
    } catch (error) {
      // A rejected start may belong to an existing call we do not own.
      active = undefined;
      detach();
      throw error;
    }
    if (signal.aborted) await stop();
    else signal.addEventListener('abort', stop, {once:true});
    return async data => {
      if (ended) {
        await stop();
        return { ended };
      }
      if (!ready) return { ready, output: [] };
      if (data) {
        await api.call('thread/realtime/appendAudio', { threadId,
          audio: { data, numChannels: 1, sampleRate: 24000, samplesPerChannel: Buffer.byteLength(data,'base64') / 2 } });
      }
      size = 0;
      return { ready, output: output.splice(0) };
    };
  };
  return command;
}
