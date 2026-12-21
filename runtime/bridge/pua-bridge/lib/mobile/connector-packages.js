import { createWriteStream, existsSync } from 'node:fs';
import { pipeline } from 'node:stream/promises';
import { createHash, randomUUID } from 'node:crypto';
import { createRequire } from 'node:module';
import { chmod, mkdir, rm, symlink, readFile, readlink, rename, writeFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { managerCommand, runManager } from '../agents/package-install.js';

// Pinned to the account SDK shipped with the app. Only vendor CLI dependencies
// need a separate npm tree. Never run downloaded package lifecycle scripts.
const version = '0.3.0-rc.2';
const packages = new Map([
  ['dingtalk', 'QGK3PobJtGjCXyi8QKZ0jj1Z3UfNMS5yTBKcK8VtYsXb73uaaOiqGUaJJt4fTgQ3DU/RUiv3fISU8bJHTPMRlg=='],
  ['feishu', 'P+jDMcUKda28GHEHtE6F2QLIXbrzXzJKBRSk39s0rkBa/DhsbEnqDsBEnjZm7XoyoiNOoiutn9bCzUPKeFv8sw=='],
  ['linear', 'udgn0Wp6lVLIZtQy2oXFlDQ9xebZUz4wz6sr3ORe2ZL7BHXBLy8sXuSOl+K9ZsaCjYogjBgGAuwxGKJSp+U90Q=='],
  ['notion', 'SZcczlgmzrekZ3oforGwOOBXWAMsGdLy7vDHHOBmiWe4T/+4anT+lwI384/yyuv/4wSLX4btDVPc8ZVEn+dUxQ=='],
  ['tencent-docs', 'LW841lHiD+k/uKTL/yCUinX3mP0C83/sW2QeEhIDG7shCOdquipyUwKrlFGLPNhqudm3qy30sEjSa0LsXJBB0w=='],
  ['tencent-meeting', 'QuK21+zbYrG0fhKuWtQF9KuYmICRqn1FDRh9/WPHlMrPEjAKRivjvL6o2tD6+LIH5hjGDc6VziGiamp13oeJoA=='],
  ['wecom', 'SUOU8VOowxhXpfrPWUiL6DjJFvzLlfZIwnJh5FGONGOtcGJg5E0TNRT92GFZmWxZ/JYESQLDOUH82yIVGvCCVA=='],
]);
export const connectorIds = [...packages.keys()];
const cli = { feishu: '@larksuite/cli@1.0.100', wecom: '@wecom/cli@1.3.4', 'tencent-meeting': '@tencentcloud/tmeet@1.1.3' };

export async function installConnector(anchor, root, id) {
  if (!packages.has(id)) throw new Error('connector-unknown');
  const name = 'dsh-' + id;
  const url = 'https://registry.npmjs.org/@deepseek-ai/' + name + '/-/' + name + '-' + version + '.tgz';
  const response = await fetch(url, { signal: AbortSignal.timeout(60000) });
  if (!response.ok) throw new Error('connector-download');
  const data = Buffer.from(await response.arrayBuffer());
  if (createHash('sha512').update(data).digest('base64') !== packages.get(id)) throw new Error('connector-integrity');
  const dir = join(root, id);
  await rm(dir, { recursive: true, force: true });
  await mkdir(dir, { recursive: true, mode: 0o700 });
  try {
    if (cli[id]) {
      const npm = managerCommand('npm');
      if (!npm) throw new Error('connector-npm');
      const result = await runManager(npm, ['install', '--prefix', dir, '--no-save', '--ignore-scripts', '--no-audit', '--no-fund',
        '--legacy-peer-deps', '--fetch-retries=1', cli[id]], { cwd: dir, signal: AbortSignal.timeout(180000) });
      if (result.code !== 0) throw new Error('connector-cli');
    }
    const { x } = createRequire(anchor)('tar');
    await new Promise((resolve, reject) => {
      x({ cwd: dir, strip: 1, strict: true }).on('error', reject).on('close', resolve).end(data);
    });
    // Resolve peer dependencies against the same Cordis instance as the service.
    await symlink(join(dirname(anchor), 'node_modules'), join(root, 'node_modules'), 'dir')
      .catch(error => { if (error.code !== 'EEXIST') throw error; });
  } catch (error) {
    await rm(dir, { recursive: true, force: true });
    throw error;
  }
}

// Existing web-profile installations stay on disk (including vendor CLIs).
// Transfer activation, not the user's overrides or legacy package ownership.
export async function adoptConnectors(home, root, records, persist) {
  const profile = join(home, 'profiles/web'), file = join(profile, 'package.json');
  let manifest;
  try { manifest = JSON.parse(await readFile(file, 'utf8')); }
  catch (error) { if (error.code === 'ENOENT') return; throw error; }
  const bundles = manifest.dsh?.profile?.bundles ?? [];
  const moved = new Set();
  for (const id of packages.keys()) {
    const name = '@deepseek-ai/dsh-' + id;
    if (!bundles.includes(name)) continue;
    if (!records.has(id)) {
      const source = join(profile, 'node_modules', name);
      try {
        if (JSON.parse(await readFile(join(source, 'package.json'), 'utf8')).version !== version) continue;
      } catch (error) { if (error.code === 'ENOENT') continue; throw error; }
      await mkdir(root, { recursive: true, mode: 0o700 });
      await symlink(source, join(root, id), 'dir').catch(async error => {
        if (error.code !== 'EEXIST' || await readlink(join(root, id)) !== source) throw error;
      });
      records.set(id, { instance: randomUUID(), enabled: true });
    }
    moved.add(name);
  }
  if (!moved.size) return;
  await persist();
  manifest.dsh.profile.bundles = bundles.filter(name => !moved.has(name));
  const tmp = file + '.' + randomUUID();
  await writeFile(tmp, JSON.stringify(manifest, null, 2) + '\n', { flag: 'wx', mode: 0o600 });
  await rename(tmp, file);
}

// The official lark-cli installer shells out to curl, absent in the Android
// rootfs. Use the same release archives and the SHA-256 pins from 1.0.100.
async function prepareLark(anchor, dir) {
  const base = join(dir, 'node_modules/@larksuite/cli/bin');
  const file = join(base, 'lark-cli');
  if (existsSync(file)) return;
  const arch = process.arch === 'arm64' ? 'arm64' : 'amd64';
  const expected = arch === 'arm64'
    ? '166e95ffaec34f82123f50316480250329884c09e71a6f92313047e2c5c3fa5d'
    : 'cd7363f731c9e5dd2becd909837922cffea8aad229d581a84eb13c6aa0ce6808';
  const name = 'lark-cli-1.0.100-linux-' + arch + '.tar.gz';
  const { x } = createRequire(anchor)('tar');
  await mkdir(base, { recursive: true });
  const tmp = join(base, randomUUID());
  await mkdir(tmp);
  try {
    for (const prefix of ['https://registry.npmmirror.com/-/binary/lark-cli/v1.0.100/',
      'https://github.com/larksuite/cli/releases/download/v1.0.100/']) {
      const archive = join(tmp, name);
      try {
        const response = await fetch(prefix + name, { signal: AbortSignal.timeout(120000) });
        if (!response.ok) continue;
        const hash = createHash('sha256');
        await pipeline(response.body, async function* (source) {
          for await (const chunk of source) { hash.update(chunk); yield chunk; }
        }, createWriteStream(archive));
        if (hash.digest('hex') !== expected) continue;
      } catch { continue; }
      await x({ cwd: tmp, file: archive, strict: true });
      await chmod(join(tmp, 'lark-cli'), 0o700);
      await rename(join(tmp, 'lark-cli'), file);
      return;
    }
    throw new Error('connector-cli');
  } finally { await rm(tmp, { recursive: true, force: true }); }
}

export async function connectorOptions(anchor, root, id) {
  const dir = join(root, id);
  if (id === 'feishu') {
    await prepareLark(anchor, dir);
    return { binDir: join(dir, 'node_modules/@larksuite/cli/bin') };
  }
  // MCP carries its own tool descriptions. Use the connector's packaged
  // documentation instead of fetching a second DSH-specific skill repository.
  if (id === 'dingtalk') return {
    skillsDir: join(dir, 'docs'),
    releaseUrls: ['https://gitee.com/dingtalk-real-ai/dingtalk-workspace-cli/releases/download',
      'https://github.com/DingTalk-Real-AI/dingtalk-workspace-cli/releases/download'],
  };
  if (['wecom','tencent-meeting'].includes(id)) return { skillsDir: join(dir, 'docs') };
  return {};
}
