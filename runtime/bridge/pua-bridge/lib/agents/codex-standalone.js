import { createHash } from 'node:crypto';
import { createWriteStream } from 'node:fs';
import { lstat, mkdtemp, readFile, realpath, rename, rm, symlink, mkdir } from 'node:fs/promises';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { runManager } from './package-install.js';

// Use the standalone installer's official package and checksums. Running
// "codex update" would fetch a shell installer and may edit the user's profile.
export async function updateStandalone({ file, spec, env }, signal, onProgress) {
  const root = join(env.CODEX_HOME || join(homedir(), '.codex'), 'packages/standalone');
  const current = join(root, 'current');
  const original = await realpath(current);
  const layout = async dir => JSON.parse(await readFile(join(dir, 'codex-package.json'), 'utf8'));
  const { target, variant } = await layout(current);
  if (variant !== 'codex' || !/^(x86_64|aarch64)-(unknown-linux-(musl|gnu)|apple-darwin)$/.test(target) ||
      !(await lstat(current)).isSymbolicLink() || await realpath(file) !== await realpath(join(current, 'bin/codex')))
    throw Error('Use the original installer for this Codex layout.');
  const name = 'codex-package-' + target + '.tar.gz';
  const version = spec.version;
  const base = 'https://github.com/openai/codex/releases/download/rust-v' + version + '/';
  const download = async asset => {
    const response = await fetch(base + asset, { signal });
    if (!response.ok) throw Error('Codex release download failed (HTTP ' + response.status + ')');
    return response;
  };
  const release = join(root, 'releases', version + '-' + target);
  const staging = await mkdtemp(join(root, '.pua-'));
  try {
    const sums = await (await download('codex-package_SHA256SUMS')).text();
    const expected = sums.split(/\r?\n/).map(line => line.trim().split(/\s+/)).find(pair => pair[1] === name)?.[0];
    if (!expected) throw Error('No checksum for this Codex package.');
    const response = await download(name);
    const total = Number(response.headers.get('content-length')) || 0;
    let received = 0, reported = 0;
    const hash = createHash('sha256');
    const archive = join(staging, 'package.tar.gz');
    await pipeline(response.body, async function* (source) {
      for await (const chunk of source) {
        hash.update(chunk);
        received += chunk.length;
        if (received === total || received - reported >= 2 ** 22) {
          onProgress?.({ stage: 'output', manager: 'codex', received, total,
            text: 'Downloading Codex ' + version + ' · ' + Math.round(received / 2 ** 20) + ' MiB' });
          reported = received;
        }
        yield chunk;
      }
    }, createWriteStream(archive), { signal });
    if (hash.digest('hex') !== expected) throw Error('Codex release checksum mismatch.');
    const unpacked = join(staging, 'package');
    await mkdir(unpacked);
    const result = await runManager({ file: 'tar', args: [] }, ['-xzf', archive], { cwd: unpacked, signal });
    if (result.code !== 0) throw Error('Unable to extract the Codex package.');
    const next = await layout(unpacked);
    if (next.target !== target || next.version !== version || next.variant !== variant || next.entrypoint !== 'bin/codex')
      throw Error('Unexpected Codex package.');
    const probe = await runManager({ file: join(unpacked, next.entrypoint), args: [] }, ['--version'], { cwd: staging, env, signal });
    if (probe.code !== 0 || !probe.tail.some(line => line.trim().endsWith(' ' + version)))
      throw Error('Codex version verification failed.');
    signal.throwIfAborted();
    if (await realpath(current) !== original) throw Error('Codex installation changed during update.');
    await rename(unpacked, release);
    const link = join(staging, 'current');
    await symlink(release, link);
    await rename(link, current);
  } finally {
    await rm(staging, { recursive: true, force: true });
  }
}
