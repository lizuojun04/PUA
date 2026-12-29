import assert from 'node:assert/strict';
import test from 'node:test';
import { policy } from '../agent-host/lib/agents/harnesses/dsh/adapter.js';

test('native DSH launch does not load a steering, approval or planning overlay', () => {
  const args = ['acp', '--profile', 'acp'];
  assert.deepEqual(policy.resolveArgs(args, '/tmp'),args);
  assert.equal(policy.steer,undefined);
});
