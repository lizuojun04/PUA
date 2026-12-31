import { mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { AgentError } from '../../errors.js';
import { goalControls } from './goals.js';
import { permissionModes } from './permissions.js';

export function sessionDeletion(file) {
  try {
    const manifest = createRequire(realpathSync(file)).resolve('@deepseek-ai/dsh-workspace/package.json');
    const { version } = JSON.parse(readFileSync(manifest, 'utf8'));
    if (/^0\.[0-3]\./.test(version)) return;
  } catch { return; }
  return {
    accepts: id => !!id,
    remove(id, _env, catalog) {
      return catalog.inspect((init, _request, service) => {
        if (init.agentInfo?.name !== 'deepseek-harness-acp') throw new AgentError('unsupported', 'Expected DSH ACP.');
        return service.remove(id);
      }, launch => {
        const service = controls();
        return { launch: service.sessionLaunch(launch, true), service };
      });
    },
  };
}

export function controls() {
  let child, id = 0, changed;
  const pending = new Map();
  const ask = message => new Promise((resolve, reject) => {
    const key = ++id;
    const timer = message.op === 'prompt' ? undefined : setTimeout(() => done(null, 'DSH session control timed out'), 15000);
    function done(value, error) {
      if (!pending.delete(key)) return;
      clearTimeout(timer);
      if (error) reject(error.code ? new AgentError(error.code, error.message) : new Error(error));
      else resolve(value);
    }
    pending.set(key, done);
    child.send({ ...message, id: key, channel: 'pua' }, error => { if (error) done(null, error.message); });
  });
  return {
    remove: sessionId => ask({ op: 'delete', sessionId }),
    sessionLaunch(launch, deletion = false) {
      const dir = mkdtempSync(join(tmpdir(), 'pua-dsh-'));
      const path = join(dir, 'controls.yml');
      const name = fileURLToPath(new URL('./controller.js', import.meta.url));
      const insert = [{ id: 'pua-session-controls', name }];
      if (deletion) {
        insert[0].inject = ['workspaceRegistry'];
        insert.unshift({ id: 'workspace', name: '@deepseek-ai/dsh-workspace' });
      }
      writeFileSync(path, JSON.stringify([{ insert }]));
      return { ...launch, args: [...launch.args, '--patch', path], ipc(process) {
        child = process;
        child.on('message', ({ id, error, result, sessionId, goal, presets }) => {
          if (goal || presets) changed?.(sessionId, goal, presets);
          else pending.get(id)?.(result, error);
        });
        child.once('close', () => {
          for (const done of pending.values()) done(null, 'DSH disconnected');
          rmSync(dir, { recursive: true, force: true });
        });
      } };
    },
    async capabilities({ init, sessionId, emit }) {
      if (init.agentInfo?.name !== 'deepseek-harness-acp') return {};
      const request = data => ask({ ...data, sessionId });
      function submit(op, prompt, requestId) {
        const content = prompt.map(block => {
          if (block.type === 'image') return { type: 'image', mediaType: block.mimeType, data: block.data };
          if (block.type === 'resource') return { type: 'file', data: block.resource.blob,
            name: decodeURIComponent(block.resource.uri.slice('attachment:///'.length)) };
          return block;
        });
        return request({ op, requestId, content });
      }
      let activeFileTurn;
      const caps = await request({ op: 'capabilities' });
      const modes = caps.presets && permissionModes(caps.presets, request, emit);
      changed = (id, change, presets) => {
        if (id !== sessionId) return;
        if (presets) modes?.update(presets);
        if (change) emit([{ type: 'goal.change', operation: change.operation, goal: change.goal }]);
      };
      if (modes) emit([{ type: 'mode.changed', modeId: modes.current() }]);
      if (caps.goal) changed(sessionId, { operation: 'update', goal: caps.goal });
      return {
        native: { history: () => request({ op: 'history' }) },
        modes,
        ...(caps.rename && { rename: { rename: title => request({ op: 'rename', title }) } }),
        ...(caps.fork && { fork: { fork: (anchor, title) => request({ op: 'fork', anchor, title }) } }),
        ...(caps.goals && { goals: goalControls(request, emit) }),
        ...(caps.files && {
          embeddedContext: true,
          submitPrompt(prompt, id) {
            if (!prompt.some(p => p.type === 'resource')) return;
            activeFileTurn = id;
            return submit('prompt', prompt, id).finally(() => { activeFileTurn = undefined; });
          },
          cancelPrompt() {
            if (!activeFileTurn) return false;
            void request({ op: 'cancel', requestId: activeFileTurn }).catch(error =>
              emit([{ type:'notice', level:'warning', text:error.message }]));
            return true;
          },
        }),
        ...(caps.steer && { submitSteer: (prompt, id) => submit('steer', prompt, id) }),
      };
    },
  };
}
