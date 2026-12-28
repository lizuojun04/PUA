import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { basename, dirname, join } from 'node:path';
import { stripVTControlCharacters } from 'node:util';
import { AgentError } from '../../errors.js';
import { cleanAgentDiagnostic } from '../../diagnostics.js';
import { hostCommand, launchableFromFile, outputTail, stopOnAbort, unfinished, LOGIN_TIMEOUT_MS, STOP_GRACE_MS, MAX_OUTPUT } from '../../login-process.js';

const PI = { backend: 'acp:pi', method: 'providers', command: 'pi auth login', login: true };
const PI_HELPER = fileURLToPath(new URL('../../pi-auth.js', import.meta.url));
const PI_OWNED = 'pua-';
const PI_LIST_TIMEOUT_MS = 30_000;
const PI_LINE_MAX = 1 << 20;
function resolve(options) {
    if (options.overridePath) {
      const base = basename(options.overridePath).toLowerCase();
      if (/^pi-acp(?:\.(?:[cm]?js))?$/.test(base)) {
        const dir = dirname(options.overridePath);
        const resolved = launchableFromFile(join(dir, 'pi'));
        if (resolved) return resolved;
        return hostCommand('pi', 'pi', { ...options, overridePath: undefined });
      }
    }
    return hostCommand('pi', 'pi', options);
}
function readLines(stream, read) {
  let rest = '';
  stream.setEncoding('utf8').on('data', text => {
    const lines = (rest + text).split('\n');
    rest = lines.pop().slice(-PI_LINE_MAX);
    for (const line of lines) {
      try { read(JSON.parse(line)); } catch {  }
    }
  });
}

function piProviders(line) {
  const rows = Array.isArray(line?.providers) && line.providers.every(row => typeof row?.id === 'string') ? line.providers : undefined;
  if (rows === undefined) return { auth: 'unknown', providers: [] };
  return { auth: rows.some(row => row.state === 'ready') ? 'ready' : 'missing', providers: rows.filter(row => !row.id.startsWith(PI_OWNED)) };
}

const httpsUrl = url => (typeof url === 'string' && url.startsWith('https://') && URL.canParse(url) ? url : undefined);
const plain = text => (typeof text === 'string' ? stripVTControlCharacters(text) : undefined);

const piPrompt = ({ type, message, placeholder, options }) => ({
  type: type === 'manual_code' ? 'code' : type, message: plain(message),
  ...(placeholder ? { placeholder: plain(placeholder) } : {}),
  ...(type === 'select' ? { options: options.map(({ id, label, description }) => ({ id, label: plain(label), ...(description ? { description: plain(description) } : {}) })) } : {}),
});

function piEvent(job, event) {
  if (event.type === 'auth_url' || event.type === 'device_code') {
    const url = httpsUrl(event.type === 'auth_url' ? event.url : event.verificationUri);
    job.challenge = { ...(url ? { url } : {}), ...(event.type === 'device_code' ? { code: plain(event.userCode) } : {}) };
    if (job.challenge.code) job.secrets.push(job.challenge.code);
    job.message = plain(event.instructions);
  } else job.message = plain(event.message);
}

const redact = (job, text) => job.secrets.reduce((result, secret) => result.replaceAll(secret, '[redacted]'), text);

const piView = (list, job) => ({
  ...PI, ...list,
  ...(job ? {
    loginId: job.id, provider: job.provider, state: job.state, ...job.challenge,
    ...(job.message ? { message: job.message } : {}),
    ...(job.prompt ? { prompt: piPrompt(job.prompt) } : {}),
    ...(job.error ? { error: job.error } : {}),
  } : {}),
});

class ProviderAuth {
  _piAsksMore = new Set();
  constructor(context) { Object.assign(this, context); }
  async auth(action, loginId, code, provider, type) {
    const entry = resolve(this._options('acp:pi')).at(-1);
    if (loginId !== undefined || action === 'submit' || action === 'cancel') {
      const job = this._jobs.get('acp:pi');
      if (job === undefined || job.id !== loginId) throw new AgentError('auth-flow-not-found', 'this login is no longer current');
      if (action === 'submit') await this._piAnswer(job, code);
      if (action === 'cancel' && job.state === 'waiting') await this._piCancel(job);
      return piView(this._piList ??= await this._piListing(entry), job);
    }
    if (action === 'status') {
      this._piList = await this._piListing(entry);
      const running = this._jobs.get('acp:pi');
      return piView(this._piList, unfinished(running) ? running : undefined);
    }
    if (!provider) throw new AgentError('bad-request', 'provider is required');
    if (action === 'logout') {
      const line = await this._piRun(entry, ['logout', provider]);
      this._piList = await this._piListing(entry);
      if (!line.done) throw new AgentError('auth-command-failed', cleanAgentDiagnostic(String(line.error ?? 'pi did not sign out')));
      this._onComplete?.('acp:pi');
      return piView(this._piList);
    }
    if (unfinished(this._jobs.get('acp:pi'))) throw new AgentError('auth-busy', 'acp:pi is already signing in');
    this._piList = await this._piListing(entry);
    if (this._piList.auth === 'unknown') throw new AgentError('auth-command-failed', 'pi\'s SDK could not be loaded on this host');
    const offered = this._piList.providers.find(row => row.id === provider);
    if (offered === undefined) throw new AgentError('unknown-provider', `pi has no sign-in for ${provider}`);
    const method = type ?? (offered.signIn ? 'oauth' : 'api_key');
    if (!(method === 'oauth' ? offered.signIn : offered.apiKey)) throw new AgentError('bad-request', `${provider} has no ${method} login`);
    if (unfinished(this._jobs.get('acp:pi'))) throw new AgentError('auth-busy', 'acp:pi is already signing in');
    const job = this._piStart(entry, provider, method);
    await Promise.race([job.step, job.done]);
    return piView(this._piList, job);
  }

  async _piCancel(job) {
    job.cancelled = true;
    job.child.stdin.end();
    const deaf = setTimeout(job.stop, STOP_GRACE_MS * 5);
    await job.done;
    clearTimeout(deaf);
  }

  async piKeyProviders() {
    let entry;
    try { entry = resolve(this._options('acp:pi')).at(-1); } catch { return undefined; }
    this._piList ??= await this._piListing(entry);
    if (this._piList.auth === 'unknown') return undefined;
    return new Set(this._piList.providers.filter(row => row.apiKey && !this._piAsksMore.has(row.id)).map(row => row.id));
  }

  async piApiKey(provider, key) {
    const entry = resolve(this._options('acp:pi')).at(-1);
    if (unfinished(this._jobs.get('acp:pi'))) throw new AgentError('auth-busy', 'acp:pi is already signing in');
    const job = this._piStart(entry, provider, 'api_key');
    await Promise.race([job.step, job.done]);
    if (job.prompt?.type === 'secret') await this._piAnswer(job, key);
    if (job.state === 'waiting') {
      await this._piCancel(job);
      this._piAsksMore.add(provider);
      return false;
    }
    if (job.state === 'failed') throw new AgentError('auth-command-failed', job.error);
    return true;
  }

  async _piAnswer(job, value) {
    if (job.state !== 'waiting') return;
    if (typeof value !== 'string' || value.length > 16 * 1024) throw new AgentError('bad-request', 'code must be a string under 16 KB');
    const prompt = job.prompt;
    if (prompt === undefined) throw new AgentError('bad-request', 'this login is not asking for anything now');
    if (prompt.type === 'select') {
      if (!prompt.options.some(option => option.id === value)) throw new AgentError('bad-request', 'code must be one of the prompt\'s option ids');
    } else if (value) {
      let param = null;
      try { param = new URL(value).searchParams.get('code'); } catch {  }
      job.secrets.push(...[value, value.trim(), param].filter(Boolean));
    }
    delete job.prompt;
    job.next();
    job.child.stdin.write(`${JSON.stringify({ answer: prompt.id, value })}\n`);
    await Promise.race([job.step, job.done]);
  }

  _piStart(entry, provider, type) {
    const job = { id: randomUUID(), backend: 'acp:pi', provider, state: 'waiting', secrets: [] };
    this._jobs.set('acp:pi', job);
    const child = spawn(process.execPath, [PI_HELPER, entry, 'login', provider, type],
      { detached: true, stdio: ['pipe', 'pipe', 'pipe'] });
    job.child = child;
    const stopping = stopOnAbort(child, this._stop.signal, LOGIN_TIMEOUT_MS);
    job.stop = stopping.stop;
    child.stdin.on('error', () => {});
    let stepped;
    job.next = () => { job.step = new Promise(resolve => { stepped = resolve; }); };
    job.next();
    let ended, stderr = '';
    readLines(child.stdout, line => {
      if (line.prompt) {
        job.prompt = line.prompt;
        stepped();
      } else if (line.step) stepped();
      else if (line.withdrawn !== undefined && line.withdrawn === job.prompt?.id) delete job.prompt;
      else if (line.event) piEvent(job, line.event);
      else if (line.done || line.error) ended = line;
    });
    child.stderr.setEncoding('utf8').on('data', text => { stderr = (stderr + text).slice(-MAX_OUTPUT); });
    child.on('error', error => { stderr += `\n${error.message}`; });
    job.done = new Promise(resolve => {
      child.once('close', async () => {
        await stopping.done;
        for (const key of ['child', 'stop', 'challenge', 'message', 'prompt']) delete job[key];
        job.state = job.cancelled ? 'cancelled' : ended?.done ? 'done' : 'failed';
        if (job.state === 'failed') {
          const reason = stopping.stopped ? 'the sign-in timed out' : String(ended?.error ?? outputTail(stderr).at(-1) ?? 'pi stopped signing in');
          job.error = cleanAgentDiagnostic(redact(job, reason));
        }
        delete job.secrets;
        if (job.state === 'done') {
          this._piList = await this._piListing(entry);
          this._onComplete?.('acp:pi');
        }
        resolve();
      });
    });
    return job;
  }

  _piRun(entry, args) {
    const run = new Promise(resolve => {
      const child = spawn(process.execPath, [PI_HELPER, entry, ...args],
        { detached: true, stdio: ['ignore', 'pipe', 'ignore'] });
      const stopping = stopOnAbort(child, this._stop.signal, PI_LIST_TIMEOUT_MS);
      let last = {};
      readLines(child.stdout, line => { last = line; });
      child.on('error', () => {});
      child.once('close', async () => {
        await stopping.done;
        resolve(last);
      });
    });
    this._checks.add(run);
    return run.finally(() => this._checks.delete(run));
  }

  async _piListing(entry) {
    return piProviders(await this._piRun(entry, ['list']));
  }

}
export const login = { view: PI, resolve, create: context => new ProviderAuth(context) };

export { providerStore } from './channel.js';
