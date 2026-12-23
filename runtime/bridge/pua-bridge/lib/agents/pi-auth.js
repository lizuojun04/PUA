import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { createInterface } from 'node:readline';
import { pathToFileURL } from 'node:url';

const PACKAGE = '@earendil-works/pi-coding-agent';
const [entry, command, providerId, type] = process.argv.slice(2);
const send = line => process.stdout.write(`${JSON.stringify(line)}\n`);
const finish = line => process.stdout.write(`${JSON.stringify(line)}\n`, () => process.exit(0));

function packageRoot() {
  for (let dir = dirname(entry); dir !== dirname(dir); dir = dirname(dir)) {
    try {
      if (JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8')).name === PACKAGE) return dir;
    } catch {  }
  }
  throw new Error(`pi does not run from ${PACKAGE}`);
}

function providers(runtime) {
  return runtime.getProviders().filter(provider => provider.auth.oauth || provider.auth.apiKey?.login).map(provider => {
    const { oauth, apiKey } = provider.auth;
    const status = runtime.getProviderAuthStatus(provider.id);
    const source = status.label ?? status.source;
    return {
      id: provider.id, name: provider.name,
      ...(oauth ? { signIn: oauth.loginLabel ?? oauth.name } : {}),
      ...(oauth?.isSubscription ? { subscription: true } : {}),
      ...(apiKey?.login ? { apiKey: apiKey.name } : {}),
      state: status.configured ? 'ready' : 'missing',
      ...(status.configured ? { via: runtime.isUsingOAuth(provider.id) ? 'oauth' : 'api_key', ...(source ? { source } : {}) } : {}),
    };
  });
}

function interaction(signal) {
  const pending = new Map();
  let next = 0;
  createInterface({ input: process.stdin })
    .on('line', line => {
      const { answer, value } = JSON.parse(line);
      pending.get(answer)?.(value);
    });
  return {
    signal,
    prompt({ signal: step, ...prompt }) {
      const id = ++next;
      const stop = step ? AbortSignal.any([signal, step]) : signal;
      return new Promise((resolve, reject) => {
        const withdraw = () => {
          pending.delete(id);
          send({ withdrawn: id });
          reject(new Error('Login cancelled'));
        };
        if (stop.aborted) return withdraw();
        stop.addEventListener('abort', withdraw, { once: true });
        pending.set(id, value => {
          pending.delete(id);
          stop.removeEventListener('abort', withdraw);
          resolve(value);
        });
        send({ prompt: { id, ...prompt } });
      });
    },
    notify(event) {
      send({ event });
      const asked = next;
      if (event.type === 'auth_url' || event.type === 'device_code') setImmediate(() => { if (next === asked) send({ step: true }); });
    },
  };
}

async function login(pi, root) {
  const settings = pi.SettingsManager.create(homedir(), pi.getAgentDir(), { projectTrusted: false });
  const http = await import(pathToFileURL(join(root, 'dist', 'core', 'http-dispatcher.js')).href).catch(() => undefined);
  http?.applyHttpProxySettings(settings.getGlobalSettings().httpProxy);
  http?.configureHttpDispatcher(settings.getHttpIdleTimeoutMs());
  const runtime = await pi.ModelRuntime.create({ allowModelNetwork: false, signal: AbortSignal.timeout(15_000) });
  const cancel = new AbortController();
  process.stdin.on('end', () => cancel.abort());
  await runtime.login(providerId, type, interaction(cancel.signal), { getDeviceId: () => settings.getOrCreateDeviceId() });
  await runtime.refresh({ providers: [providerId], signal: AbortSignal.any([cancel.signal, AbortSignal.timeout(15_000)]) })
    .catch(() => {});
  await runtime.settleCredentialWrites();
}

try {
  const root = packageRoot();
  const pi = await import(pathToFileURL(join(root, JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')).main)).href);
  if (command === 'login') {
    await login(pi, root);
    finish({ done: true });
  } else {
    const runtime = await pi.ModelRuntime.create({ allowModelNetwork: false, signal: AbortSignal.timeout(15_000) });
    if (command === 'list') finish({ providers: providers(runtime) });
    else {
      const signal = AbortSignal.timeout(15_000);
      if ((await runtime.listCredentials({ signal })).some(credential => credential.providerId === providerId)) {
        await runtime.logout(providerId, { signal });
      }
      finish({ done: true });
    }
  }
} catch (error) {
  finish({ error: error instanceof Error ? error.message : String(error) });
}
