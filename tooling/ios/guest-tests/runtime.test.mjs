import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = fileURLToPath(new URL('../../../', import.meta.url));
test('generated iOS overrides preserve real tool approval, tickets and Worker routing', t => {
  assert.ok(process.env.IOS_GUEST_TEST_PREFIX, 'Set IOS_GUEST_TEST_PREFIX to an isolated, OHOS-patched locked DSH prefix');
  const temporary = realpathSync(mkdtempSync(join(tmpdir(), 'ios-guest-runtime-')));
  try {
    const fixture = join(temporary, 'runtime');
    execFileSync('python3', ['-I', '-B', join(repo, 'tooling/ios/tests/guest-runtime-fixture.py'),
      resolve(process.env.IOS_GUEST_TEST_PREFIX), fixture], { encoding: 'utf8' });
    const env = { ...process.env };
    delete env.NODE_TEST_CONTEXT;
    for (const flags of [[], ['--jitless']]) {
      const result = spawnSync(process.execPath, [...flags,
        '--import', join(repo, 'runtime/ohos/sim/marker.mjs'),
        '--import', join(fixture, 'runtime/ios/guest/overrides.mjs'),
        '--import', join(fixture, 'runtime/ohos/process/node-worker-preload.mjs'),
        '--test', '--test-reporter=tap', join(fixture, 'fixture.test.mjs'),
        join(fixture, 'root-grants-channel.test.mjs'), join(fixture, 'filesystem.test.mjs')],
      { encoding: 'utf8', timeout: 90000, env });
      t.diagnostic(`${flags.join(' ') || 'JIT'}\n${result.stdout}\n${result.stderr}`);
      assert.equal(result.error, undefined);
      assert.equal(result.status, 0, result.stdout + result.stderr);
      assert.match(result.stdout, /# tests 26\b/);
      assert.match(result.stdout, /# skipped 0\b/);
    }
  } finally {
    rmSync(temporary, { recursive: true, force: true });
  }
});
