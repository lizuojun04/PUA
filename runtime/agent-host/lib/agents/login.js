import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { adapterPolicy } from './harness-policy.js';
import { injectNodeDir } from './cli-env.js';
import { AgentError } from './errors.js';
import { cleanAgentDiagnostic } from './diagnostics.js';

import { bundledPlugins } from './harness-plugins.js';
import { hostCommand, outputTail, stopOnAbort, LOGIN_TIMEOUT_MS, MAX_OUTPUT, unfinished } from './login-process.js';

const flows = new Map([...bundledPlugins].flatMap(([id, p]) => p.services.login ? [[id, p.services.login]] : []));
function commandOf(backend, fallback, options) {
  const flow = flows.get(backend);
  if (flow?.resolve) return flow.resolve(options, fallback);
  const executable = flow?.executable ?? adapterPolicy(backend).loginCommand;
  if (!executable) throw new AgentError('unsupported', 'No login executable');
  return hostCommand(...executable, options);
}

async function checkStatus(backend, [file, ...args], signal, job, env) {
  const effectiveEnv = env ?? process.env;
  const flow = flows.get(backend);
  if (flow.signedIn?.(effectiveEnv)) return 'ok';
  const argv = flow.status;
  const spawnEnv = injectNodeDir(effectiveEnv);
  return new Promise(resolve => {
    const child = spawn(file, [...args, ...argv], { detached: true, stdio: ['ignore', 'pipe', 'pipe'], env: spawnEnv });
    const stopping = stopOnAbort(child, signal, 10_000);
    if (job) { job.child = child; job.stop = stopping.stop; }
    let stdout = '', stderr = '', failed = false;
    for (const [name, stream] of [['stdout', child.stdout], ['stderr', child.stderr]]) {
      let bytes = 0;
      stream.setEncoding('utf8').on('data', text => {
        bytes += Buffer.byteLength(text);
        if (bytes > MAX_OUTPUT) { stopping.stop(); return; }
        if (name === 'stdout') stdout += text; else stderr += text;
      });
    }
    child.on('error', () => { failed = true; });
    child.once('close', async code => {
      await stopping.done;
      if (job) { delete job.child; delete job.stop; }
      let auth = 'unknown';
      if (!failed && !stopping.stopped) {
        if (code === 0) auth = 'ok';
        else if (code === 1 && (flow.missing?.(stdout + stderr) ?? true)) auth = 'missing';
      }
      resolve(auth);
    });
  });
}

function pastedCode(value) {
  const code = typeof value === 'string' ? value.trim() : '';
  if (!/^[\x20-\x7e]+$/.test(code) || code.length >= 4096) {
    throw new AgentError('bad-request', 'code must be one printable line under 4 KB');
  }
  return code;
}

const view = job => ({ ...flows.get(job.backend).view, loginId: job.id, state: job.state, ...job.challenge,
  ...(job.error ? { error: job.error } : {}), ...(job.tail ? { tail: job.tail } : {}) });
export class AgentLogin {
  #jobs = new Map();
  #checks = new Set();
  #accounts = new Map();
  #onComplete;
  #fallbacks;
  #resolveOverride;
  #resolveEnv;
  #locateExecutable;
  #stop = new AbortController();

  constructor({ onComplete, fallbacks = {}, resolveOverride, resolveEnv, locateExecutable } = {}) {
    this.#onComplete = onComplete;
    this.#fallbacks = fallbacks;
    this.#resolveOverride = resolveOverride;
    this.#resolveEnv = resolveEnv;
    this.#locateExecutable = locateExecutable;
    for (const [id, flow] of flows) {
      if (flow.create) this.#accounts.set(id, flow.create({
        _jobs: this.#jobs, _checks: this.#checks, _stop: this.#stop, _onComplete: onComplete,
        _options: backend => this.#options(backend),
      }));
    }
  }

  #options(backend) {
    const env = this.#resolveEnv?.();
    return {
      overridePath: this.#resolveOverride?.(backend),
      env,
      locateExecutable: this.#locateExecutable?.(),
    };
  }

  executable(backend) { return commandOf(backend, this.#fallbacks[backend], this.#options(backend))[0]; }

  providers(backend) { return this.#accounts.get(backend); }

  finished(backend) { return this.#jobs.get(backend)?.done; }

  cancelled(backend) { return this.#jobs.get(backend)?.state === 'cancelled'; }

  changed(backend) {
    const job = this.#jobs.get(backend);
    return job?.signedOut || job?.state === 'completed' || job?.state === 'done';
  }

  failSync(backend, error) {
    const job = this.#jobs.get(backend);
    job.state = 'failed';
    job.error = error.code ?? 'auth-sync-failed';
    job.tail = [cleanAgentDiagnostic(error.message)];
  }

  signingIn(backend) {
    return unfinished(this.#jobs.get(backend));
  }

  installed(backend) {
    try { return Boolean(commandOf(backend, this.#fallbacks[backend], this.#options(backend))); } catch { return false; }
  }

  async auth(backend, action, loginId, force = false, code = undefined, provider = undefined, type = undefined) {
    const { account } = adapterPolicy(backend);
    if (account) return account({ backend, action, provider, env: this.#options(backend).env,
      signOut: args => this.#signOut(backend, args) });
    if (!flows.has(backend)) throw new AgentError('unsupported', 'this backend has no host login');
    if (this.#accounts.has(backend)) return this.#accounts.get(backend).auth(action, loginId, code, provider, type);
    if (action === 'logout') {
      await this.#signOut(backend, flows.get(backend).logout ?? ['logout']);
      return { ...flows.get(backend).view, state: 'completed', auth: 'missing' };
    }
    if (loginId !== undefined || action === 'cancel' || action === 'submit') {
      const job = this.#jobs.get(backend);
      if (job === undefined || job.id !== loginId) throw new AgentError('auth-flow-not-found', 'this login is no longer current');
      if (action === 'submit') return this.#submit(job, code);
      if (action === 'cancel' && unfinished(job)) {
        job.cancelled = true;
        job.stop?.();
        await job.checking;
        await job.done;
      }
      return view(job);
    }
    const current = this.#jobs.get(backend);
    const options = this.#options(backend);
    if (action === 'status') {
      if (!flows.get(backend).status) return unfinished(current) ? view(current) : { ...flows.get(backend).view, auth: 'unknown' };
      let auth = 'unknown';
      if (!unfinished(current)) {
        const check = checkStatus(backend, commandOf(backend, this.#fallbacks[backend], options), this.#stop.signal, undefined, options.env);
        this.#checks.add(check);
        auth = await check;
        this.#checks.delete(check);
      }
      const active = this.#jobs.get(backend);
      return unfinished(active) ? { ...view(active), auth: 'unknown' } : { ...flows.get(backend).view, auth };
    }
    const command = commandOf(backend, this.#fallbacks[backend], options);
    if (unfinished(current)) throw new AgentError('auth-busy', `${backend} is already signing in`);
    const job = { id: randomUUID(), backend, state: 'starting', env: options.env };
    this.#jobs.set(backend, job);
    if (!flows.get(backend).checkBeforeLogin) {
      this.#start(job, command);
      await Promise.race([job.prompted, job.done]);
      return view(job);
    }
    job.checking = checkStatus(backend, command, this.#stop.signal, job, options.env);
    const auth = await job.checking;
    if (this.#stop.signal.aborted) throw new AgentError('disposed', 'agent login is closed');
    if (job.cancelled) { job.state = 'cancelled'; return view(job); }
    if (auth === 'ok') {
      if (!force) {
        this.#jobs.delete(backend);
        throw new AgentError('auth-already-signed-in', flows.get(backend).executable[1] + ' is already signed in on this host');
      }
      job.checking = this.#logout(job, command);
      const result = await job.checking;
      job.signedOut = result.code === 0;
      if (this.#stop.signal.aborted) throw new AgentError('disposed', 'agent login is closed');
      if (job.cancelled) { job.state = 'cancelled'; return view(job); }
      if (result.code !== 0) {
        job.state = 'failed';
        job.error = 'auth-command-failed';
        job.tail = result.tail;
        return view(job);
      }
    }
    this.#start(job, command);
    return view(job);
  }

  async #submit(job, value) {
    if (flows.get(job.backend).stdin !== 'pipe') throw new AgentError('unsupported', 'this login takes no code');
    const code = pastedCode(value);
    if (job.state !== 'waiting') return view(job);
    if (!job.submitted) {
      job.submitted = true;
      let param = null;
      try { param = new URL(code).searchParams.get('code'); } catch {  }
      job.secrets = [code, param].filter(Boolean);
      job.child.stdin.end(`${code}\n`);
    }
    await job.done;
    return view(job);
  }

  async #signOut(backend, args) {
    if (this.signingIn(backend)) throw new AgentError('auth-busy', 'Sign-in is in progress.');
    const options = this.#options(backend);
    const command = commandOf(backend, this.#fallbacks[backend], options);
    const job = { backend, state: 'starting', env: options.env };
    this.#jobs.set(backend, job);
    try {
      job.done = flows.get(backend)?.signOut ? flows.get(backend).signOut(command, options.env ?? process.env) : this.#logout(job, command, args);
      const result = await job.done;
      if (result.code !== 0) throw new AgentError('auth-command-failed', 'Sign-out failed on this host.');
      this.#onComplete?.(backend);
    } finally {
      this.#jobs.delete(backend);
    }
  }

  #logout(job, [file, ...args], logout = ['logout']) {
    const child = spawn(file, [...args, ...logout], { detached: true, stdio: ['ignore', 'pipe', 'pipe'], env: injectNodeDir(job.env ?? process.env) });
    job.child = child;
    const stopping = stopOnAbort(child, this.#stop.signal, 10_000);
    job.stop = stopping.stop;
    let output = '';
    const read = text => { output = (output + text).slice(-MAX_OUTPUT); };
    for (const stream of [child.stdout, child.stderr]) stream.setEncoding('utf8').on('data', read);
    return new Promise(resolve => {
      child.on('error', error => read(`\n${error.message}`));
      child.on('close', async code => {
        await stopping.done;
        delete job.child;
        delete job.stop;
        resolve({ code: stopping.stopped ? null : code, tail: outputTail(output) });
      });
    });
  }

  #start(job, [file, ...args]) {
    const flow = flows.get(job.backend);
    const child = spawn(file, [...args, ...flow.args], { detached: true, stdio: [flow.stdin, 'pipe', 'pipe'], env: injectNodeDir(job.env ?? process.env) });
    job.child = child;
    const stopping = stopOnAbort(child, this.#stop.signal, LOGIN_TIMEOUT_MS);
    job.stop = stopping.stop;
    child.stdin?.on('error', () => {});
    let output = '';
    let prompted;
    job.prompted = new Promise(resolve => { prompted = resolve; });
    const read = text => {
      output = (output + text).slice(-MAX_OUTPUT);
      if (job.state !== 'starting') return;
      const found = flow.challenge(output);
      if (found === null) {
        job.error = 'auth-output-unsupported';
        job.stop();
      } else if (found) {
        job.challenge = found;
        if (found.code) job.secrets = [found.url, found.code];
        job.state = 'waiting';
        prompted();
      }
    };
    for (const stream of [child.stdout, child.stderr]) stream.setEncoding('utf8').on('data', read);
    job.done = new Promise(resolve => {
      child.on('error', error => { job.error ??= 'auth-command-failed'; output = `${output}\n${error.message}`.slice(-MAX_OUTPUT); });
      child.on('close', async (exitCode, signal) => {
        await stopping.done;
        delete job.child;
        delete job.stop;
        delete job.challenge;
        job.state = job.cancelled ? 'cancelled'
          : stopping.stopped ? (job.error ? 'failed' : 'timed-out')
          : exitCode === 0 ? 'completed'
          : signal && !job.error ? 'timed-out'
          : 'failed';
        if (job.state === 'failed') {
          job.error ??= 'auth-command-failed';
          job.tail = outputTail(job.secrets?.reduce((text, secret) => text.replaceAll(secret, '[redacted]'), output) ?? output);
        }
        delete job.secrets;
        if (job.state === 'completed') this.#onComplete?.(job.backend);
        resolve();
      });
    });
  }

  async dispose() {
    const jobs = [...this.#jobs.values()];
    for (const job of jobs) job.cancelled = true;
    this.#stop.abort();
    await Promise.all([
      ...this.#checks,
      ...jobs.map(async job => { await job.checking; await job.done; }),
    ]);
  }
}
