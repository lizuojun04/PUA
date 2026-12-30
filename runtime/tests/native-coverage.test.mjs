import assert from 'node:assert/strict';
import test from 'node:test';
import { advertised, checkCoverage, drift } from '../lib/check-native-coverage.mjs';

test('all bundled harnesses load and retain reviewed policy, driver and protocol entry points', () => {
  assert.deepEqual(checkCoverage().errors, []);
});

test('unreviewed native additions and removals fail the schema comparison', () => {
  const baseline = { methods: ['session/load', 'initialize'] };
  const changed = { methods: ['initialize', 'session/extend'] };
  assert.deepEqual(drift('example', baseline, changed), [
    'example.methods added session/extend', 'example.methods removed session/load',
  ]);
  const { errors } = checkCoverage({ acp: { SessionUpdate: ['future_event'] } });
  assert.ok(errors.includes('acp.SessionUpdate added future_event'));
  assert.ok(errors.includes('acp.SessionUpdate removed plan_removed'));
});

test('ACP probes compare declarations and report unreviewed handshake changes', () => {
  const flags = advertised({
    agentCapabilities:{ loadSession:true, promptCapabilities:{image:false}, sessionCapabilities:{close:{}} },
    _meta:{steering:{supported:true}},
  });
  assert.deepEqual(flags,['loadSession', 'sessionCapabilities.close', 'steering.supported']);
  const { errors } = checkCoverage({harnesses:{'acp:dsh':flags}});
  assert.ok(errors.includes('acp:dsh.advertised added loadSession'));
  assert.ok(errors.includes('acp:dsh.advertised removed sessionCapabilities.resume'));
});
