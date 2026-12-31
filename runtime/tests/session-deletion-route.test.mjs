import assert from 'node:assert/strict';
import { test } from 'node:test';
import { pathToFileURL } from 'node:url';
import { resolve } from 'node:path';

const { createSessionDeletion } = await import(
  pathToFileURL(resolve(process.env.DSH_SESSION_DELETION_ROUTE ?? 'runtime/bridge/pua-bridge/lib/session-deletion.js'))
);

const CAP = '/pua/v1/sessions/deletion';
const DEL = '/pua/v1/sessions/delete';

function harness({ busy = false, fail, supported = true, deleted = ['s1', 'child'] } = {}) {
  const calls = [], logs = [];
  const services = {
    sessionPersistence: { capabilities: () => ({ delete: supported }) },
    workspaceRegistry: {
      async deleteSession(id) {
        calls.push(['delete', id]);
        if (fail) throw fail;
        return deleted;
      },
    },
  };
  const ctx = {
    get: name => services[name],
    async waterfall(name, args, initial) {
      assert.equal(name, 'workspace/session-activity');
      calls.push(['activity', args.sessionId]);
      return busy ? [{ kind: 'turn' }] : initial();
    },
  };
  const routes = createSessionDeletion(ctx, {
    readBody: async (req) => Buffer.from(await read(req)),
    send: (res, status, body) => logs.push([status, body]),
  });
  const read = async (req) => {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    return Buffer.concat(chunks).toString('utf8');
  };
  const request = (method, path, { body, contentType = 'application/json' } = {}) => {
    const req = {
      method,
      headers: { 'content-type': contentType },
      resume() {},
      async *[Symbol.asyncIterator]() {
        if (body !== undefined) yield Buffer.from(body);
      },
    };
    return routes.handle(req, {}, path).then((handled) => ({ handled, last: logs.at(-1) }));
  };
  return { request, calls, logs, services };
}

test('unknown paths are not handled', async () => {
  const h = harness();
  assert.equal((await h.request('GET', '/pua/v1/other')).handled, false);
  assert.deepEqual(h.logs, []);
});

test('capability is false when the native service is absent, and only GET is allowed', async () => {
  const plain = createSessionDeletion({ get: () => undefined, logger: { warn() {} } }, {
    readBody: async () => Buffer.from(''),
    send: (res, status, body) => plainLogs.push([status, body]),
  });
  const plainLogs = [];
  const req = { method: 'GET', headers: {}, resume() {} };
  assert.equal(await plain.handle(req, {}, CAP), true);
  assert.deepEqual(plainLogs, [[200, { supported: false, version: 1 }]]);

  const logs = [];
  const routes = createSessionDeletion({ get: () => undefined }, {
    readBody: async () => Buffer.from(''),
    send: (res, status, body) => logs.push([status, body]),
  });
  await routes.handle({ method: 'POST', headers: {}, resume() {} }, {}, CAP);
  assert.equal(logs[0][0], 405);
  assert.equal(logs[0][1].error.code, 'unavailable');
});

test('advertise only the native workspace service with deletable storage', async () => {
  assert.deepEqual((await harness().request('GET', CAP)).last, [200, { supported: true, version: 1 }]);
  const missing = harness();
  delete missing.services.workspaceRegistry.deleteSession;
  for (const h of [missing, harness({ supported: false })]) {
    assert.deepEqual((await h.request('GET', CAP)).last, [200, { supported: false, version: 1 }]);
    assert.equal((await h.request('POST', DEL, { body: '{"sessionId":"s1"}' })).last[0], 503);
    assert.deepEqual(h.calls, []);
  }
});

test('the mutation refuses non-JSON, malformed, oversized and extra-field bodies without deleting', async () => {
  const h = harness();
  assert.equal((await h.request('POST', DEL, { contentType: 'text/plain', body: '{}' })).last[0], 415);
  for (const body of ['', 'not json', '{}', '{"sessionId":""}', '{"sessionId":"a\\u0000b"}', '{"sessionId":"s","extra":1}', '[]', 'null']) {
    const { last } = await h.request('POST', DEL, { body });
    assert.equal(last[0], 400, body);
    assert.equal(last[1].error.code, 'failed');
  }
  const long = await h.request('POST', DEL, { body: JSON.stringify({ sessionId: 'x'.repeat(300) }) });
  assert.equal(long.last[0], 400);
  assert.deepEqual(h.calls.filter(([kind]) => kind === 'delete'), []);
});

test('an unavailable host answers 503 and never runs the destructive path', async () => {
  const ctx = { get: () => undefined };
  const logs = [];
  const routes = createSessionDeletion(ctx, {
    readBody: async () => Buffer.from('{"sessionId":"s"}'),
    send: (res, status, body) => logs.push([status, body]),
  });
  await routes.handle({ method: 'POST', headers: { 'content-type': 'application/json' }, resume() {} }, {}, DEL);
  assert.equal(logs[0][0], 503);
  assert.equal(logs[0][1].error.code, 'unavailable');
});

const remove = h => h.request('POST', DEL, { body: '{"sessionId":"s1"}' });

test('report success only when DSH confirms the requested root, without manually removing descendants', async () => {
  const h = harness();
  assert.deepEqual((await remove(h)).last, [200, { deleted: true, sessionId: 's1' }]);
  assert.deepEqual(h.calls, [['activity', 's1'], ['delete', 's1']]);
  assert.equal((await remove(harness({ deleted: ['other'] }))).last[0], 500);
});

test('active turns refuse deletion before calling the workspace service', async () => {
  const h = harness({ busy: true });
  assert.equal((await remove(h)).last[1].error.code, 'session-active');
  assert.deepEqual(h.calls, [['activity', 's1']]);
});

test('native refusals map to stable codes without leaking host details', async () => {
  for (const [name, status, code] of [
    ['WorkspaceSessionReleaseTimeoutError', 409, 'session-active'],
    ['WorkspaceSessionDeleteOriginError', 409, 'session-related'],
    ['SessionAlreadyOwnedError', 409, 'writer-held'],
    ['WorkspaceUnknownSessionError', 404, 'not-found'],
    ['WorkspaceSessionDeleteUnsupportedError', 503, 'unavailable'],
    ['Error', 500, 'failed'],
  ]) {
    const h = harness({ fail: Object.assign(new Error('/private/path leaked'), { name }) });
    const { last } = await remove(h);
    assert.equal(last[0], status);
    assert.equal(last[1].error.code, code);
    assert.doesNotMatch(JSON.stringify(last[1]), /private|stack/);
  }
});
