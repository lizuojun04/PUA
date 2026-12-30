import assert from 'node:assert/strict';
import test from 'node:test';
import { advertised, checkCoverage, drift, verifyBehavior } from '../lib/check-native-coverage.mjs';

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
  const { errors } = checkCoverage({harnesses:{'dsh':flags}});
  assert.ok(errors.includes('dsh.advertised added loadSession'));
  assert.ok(errors.includes('dsh.advertised removed sessionCapabilities.resume'));
});

test('coverage rejects empty, failed or skipped behavior suites, even with a clean inventory', () => {
  const fake = (stdout,status = 0) => () => ({stdout,status});
  assert.throws(() => verifyBehavior('host+tui',fake('# pass 0')));
  assert.throws(() => verifyBehavior('host+tui',fake('# pass 3\n# skipped 1')));
  assert.throws(() => verifyBehavior('host+tui',fake('# pass 3',1)));
  assert.throws(() => verifyBehavior('flutter',fake('00:02 +1 ~2: All tests passed!')));
  assert.match(verifyBehavior('flutter',fake('00:02 +3: All tests passed!')),/3 behavior checks/);
});
