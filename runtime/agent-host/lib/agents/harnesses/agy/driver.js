import { linkChallenge } from '../../login-process.js';
import { managedPrefix } from '../../managed-prefix.js';
import { createHash } from 'node:crypto';
import { lstatSync, chmodSync, copyFileSync, createWriteStream, existsSync, mkdirSync, mkdtempSync, renameSync, rmSync } from 'node:fs';
import { tmpdir, homedir } from 'node:os';
import { join, dirname } from 'node:path';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { cleanAgentDiagnostic } from '../../diagnostics.js';
import { runManager } from '../../package-install.js';
import { unlink } from 'node:fs/promises';
import { readFileSync } from 'node:fs';
import { storeFailed, writeJson } from '../../channel-files.js';

export const login = {
  view: { backend: 'acp:agy', method: 'paste-code', command: 'agy acp --login', login: true },
  executable: ['agy','agy'], status: ['login','--status'],
  args: ['acp','--login'], stdin: 'pipe', challenge: linkChallenge(['accounts.google.com']),
};

// Distribution

const MB = 1 << 20;

function agyPlatform() {
  const arch = { x64: 'amd64', arm64: 'arm64' }[process.arch];
  if (process.platform !== 'linux' || !arch) return undefined;
  const musl = ['libc.musl-x86_64.so.1', 'libc.musl-aarch64.so.1', 'ld-musl-x86_64.so.1', 'ld-musl-aarch64.so.1']
    .some(name => existsSync(`/lib/${name}`));
  return `linux_${arch}${musl ? '_musl' : ''}`;
}

export const agyRelease = {
  manifests: 'https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests',
  platform: agyPlatform(),
  dir: managedPrefix ? join(managedPrefix, 'bin') : '/usr/local/bin',
};

async function download(url, signal) {
  const response = await fetch(url, { signal });
  if (!response.ok) throw new Error(`Download failed: HTTP ${response.status} from ${new URL(url).host}`);
  return response;
}

async function installAgy({ signal, onProgress, destination = agyRelease.dir, expected }) {
  const tail = [];
  const line = (text, bytes) => {
    tail.push(text);
    onProgress?.({ stage: 'output', manager: 'agy', text, ...bytes });
  };
  onProgress?.({ stage: 'starting', manager: 'agy' });
  const dir = mkdtempSync(join(tmpdir(), 'dsh-agent-install-'));
  try {
    const { version = 'latest', url, sha512 } = await (await download(`${agyRelease.manifests}/${agyRelease.platform}.json`, signal)).json();
    if (expected && version !== expected) throw new Error('The agy release changed. Check for updates again.');
    if (typeof url !== 'string' || !/^[0-9a-f]{128}$/i.test(sha512)) throw new Error('The agy release manifest has no download URL or SHA-512.');
    const response = await download(url, signal);
    const total = Number(response.headers.get('content-length')) || 0;
    const size = received => `${Math.round(received / MB)}${total ? `/${Math.round(total / MB)}` : ''} MB`;
    line(`Downloading agy ${version} (${size(0)})`, { received: 0, total });
    const payload = join(dir, 'payload');
    const hash = createHash('sha512');
    let received = 0, reported = 0;
    await pipeline(Readable.fromWeb(response.body), async function* (chunks) {
      for await (const chunk of chunks) {
        hash.update(chunk);
        received += chunk.length;
        if (received - reported >= 8 * MB || received === total) {
          reported = received;
          line(`Downloaded ${size(received)}`, { received, total });
        }
        yield chunk;
      }
    }, createWriteStream(payload), { signal });
    if (hash.digest('hex') !== sha512.toLowerCase()) {
      line('The download does not match the release checksum; nothing was installed.');
      return { code: 1, tail };
    }
    let binary = payload;
    if (url.includes('.tar.gz')) {
      const extracted = await runManager({ file: 'tar', args: [] }, ['-xzf', 'payload', 'antigravity'], { cwd: dir, signal, onLine: line });
      if (extracted.code !== 0) return { code: extracted.code, tail };
      binary = join(dir, 'antigravity');
    }
    signal?.throwIfAborted();
    mkdirSync(destination, { recursive: true });
    const staged = join(destination, `.agy-${process.pid}`);
    try {
      copyFileSync(binary, staged);
      chmodSync(staged, 0o755);
      renameSync(staged, join(destination, 'agy'));
    } finally {
      rmSync(staged, { force: true });
    }
    line(`Installed agy ${version}.`);
    return { code: 0, tail };
  } catch (error) {
    if (!signal?.aborted) line(cleanAgentDiagnostic([error.message, error.cause?.message].filter(Boolean).join(': ')));
    return { code: null, tail };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}


export const distribution = {
  manager: 'agy', release: agyRelease,
  spec: ({ kind }) => agyRelease.platform ? { kind, version: 'latest' } : undefined,
  install: ({signal, onProgress, update}) => installAgy({ signal, onProgress, destination: update?.destination, expected: update?.spec.version }),
  uninstall({prefix}) {
    if (!prefix) return;
    const file = join(prefix, 'bin/agy');
    if (lstatSync(file, { throwIfNoEntry: false })?.isFile()) {
      return { target: managedPrefix ? file : '/usr/local/bin/agy', remove: () => unlink(file) };
    }
    return;
  },
  target({row, base, file, managed}) {
    const local = join(homedir(), '.local/bin/agy');
    const standalone = !row.overridePath && file === local && lstatSync(file, { throwIfNoEntry: false })?.isFile();
    return { ...base, releaseURL: agyRelease.manifests + '/' + agyRelease.platform + '.json', destination: managed ? agyRelease.dir : standalone ? dirname(file) : undefined };
  },
};


function agyMetadata(dir) {
  const file = join(dir, 'api-keys.json');
  const read = () => {
    try { return JSON.parse(readFileSync(file, 'utf8')); }
    catch (error) {
      if (error.code === 'ENOENT') return { active: null, keys: [] };
      throw storeFailed();
    }
  };
  const update = change => {
    const data = read();
    change(data);
    writeJson(file, data);
  };
  return {
    read() { const data = read(); return { active: data.active, channels: data.keys }; },
    save(row) {
      update(data => {
        const index = data.keys.findIndex(key => key.id === row.id);
        if (index < 0) data.keys.push(row);
        else data.keys[index] = row;
      });
    },
    setActive(id) { update(data => { data.active = id; }); },
    remove(id) {
      update(data => {
        data.keys = data.keys.filter(key => key.id !== id);
        if (data.active === id) data.active = null;
      });
    },
  };
}

export function clearAgyAuthResidue(dir) {
  const file = join(dir, 'agy-auth.json');
  try {
    const data = JSON.parse(readFileSync(file, 'utf8'));
    if (data?.methodId === 'gemini-api-key') rmSync(file, { force: true });
  } catch {  }
}

export const keys = {
  file: 'api-keys.json', rows: 'keys', variable: 'GEMINI_API_KEY',
  stores: (_, dir) => ({ channels: agyMetadata(dir), clear: () => clearAgyAuthResidue(dir) }),
  serialize: ({ id, name, tokenRef }) => ({ id, name, tokenRef }),
};

export function environment({ isGateway, gatewayEndpoint, channel, extra, effectiveKey }) {
  const baseUrl = isGateway ? gatewayEndpoint.rootUrl : (channel.endpoints?.gemini || undefined);
  return {
    ...extra,
    GEMINI_API_KEY: effectiveKey,
    ...(baseUrl ? { GOOGLE_GEMINI_BASE_URL: baseUrl } : {}),
  };
}

export { native } from './native.js';
