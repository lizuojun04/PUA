import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { AgentHub } from '../agent-host/lib/agents/hub.js';
import { prepareImages } from '../agent-host/lib/tui/images.js';
import { Transcript } from '../agent-host/lib/tui/transcript.js';
import { serve } from '../agent-host/lib/agents/routes.js';

const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQrgDAAxOwIE7x6DkQAAAABJRU5ErkJggg==';
const GIF = 'R0lGODdhAgADAIEAAP8AAAAAAAAAAAAAACwAAAAAAgADAAAIBgABCBwYEAA7';
const WEBP = 'UklGRjwAAABXRUJQVlA4IDAAAADQAQCdASoCAAMAAUAmJaACdLoB+AADsAD+8ut//NgVzXPv9//S4P0uD9Lg/9KQAAA=';
const WEBP_LOSSLESS = 'UklGRhwAAABXRUJQVlA4TA8AAAAvAYAAEAcQ/Y8CBiKi/wEA';
const WEBP_ALPHA = 'UklGRl4AAABXRUJQVlA4WAoAAAAQAAAAAQAAAgAAQUxQSAcAAAAAgICAgICAAFZQOCAwAAAA0AEAnQEqAgADAAFAJiWgAnS6AfgAA7AA/vLrf/zYFc1z7/f/0uD9Lg/S4P/SkAAA';
const JPEG = '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAADAAIDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDi6KKK+ZP3E//Z';
const pngBytes = Buffer.from(PNG, 'base64');
const wireImage = (extra = {}) => ({ mediaType: 'image/png', base64: PNG, name: 'picture.png', ...extra });
const limits = {
  mediaTypes: ['image/png', 'image/jpeg', 'image/gif', 'image/webp'],
  maxImageBytes: 5 * 1024 * 1024,
  maxImagesPerMessage: 8,
  maxMessageImageBytes: 20 * 1024 * 1024,
  maxImageDimension: 8000,
  maxImagePixels: 64_000_000,
};

class Socket extends EventEmitter {
  sent = [];
  nextId = 0;
  send(text) { this.sent.push(JSON.parse(text)); this.emit('sent'); return true; }
  close() { this.emit('close'); }
  request(message) {
    const id = ++this.nextId;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => { this.off('sent', receive); reject(new Error(`no ${message.op} reply`)); }, 2000);
      const receive = () => {
        const reply = this.sent.find(row => row.id === id);
        if (reply) { clearTimeout(timer); this.off('sent', receive); resolve(reply); }
      };
      this.on('sent', receive);
      this.emit('message', JSON.stringify({ id, ...message }));
    });
  }
}

const gone = ref => assert.rejects(ref.read(), { code: 'ENOENT' });

async function setup(t, { imageLimits = limits, submit, dispose } = {}) {
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-images-test-'));
  const listeners = new Set();
  const session = {
    ref: { backendId: 'codex', sessionId: 's1' }, cwd: dataRoot, status: 'idle', submitted: [],
    capabilities: { native: {}, ...(imageLimits ? { images: { limits: imageLimits } } : {}) },
    history: async () => [{ type: 'session.ready', sessionId: 's1', cwd: dataRoot, model: 'test' }],
    subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    emit(batch) { for (const listener of listeners) listener(batch); },
    async submit(input) { this.submitted.push(input); return submit ? submit(input, session) : { accepted: true }; },
    async dispose() { this.status = 'disposed'; await dispose?.(); },
  };
  const backend = { id: 'codex', descriptor: { label: 'Test' }, open: async () => session };
  const module = { codexBackend: backend, claudeBackend: { id: 'claude' }, ACP_PRESETS: [] };
  const hub = new AgentHub({ dataRoot, load: async () => module });
  t.after(async () => { await hub.dispose(); rmSync(dataRoot, { recursive: true, force: true }); });
  const key = await hub.start({ backendId: 'codex', target: { kind: 'create', cwd: dataRoot } });
  const socket = new Socket();
  serve(socket, hub);
  return { hub, key, socket, session };
}

test('submit stages real ImageRefs the backend can read after a disconnect, until the session closes', async t => {
  const { hub, key, socket, session } = await setup(t);
  for (const [mediaType, base64] of [['image/png', PNG], ['image/jpeg', JPEG], ['image/gif', GIF],
    ['image/webp', WEBP], ['image/webp', WEBP_LOSSLESS], ['image/webp', WEBP_ALPHA]]) {
    const reply = await socket.request({ op: 'submit', key, input: { text: 'look', clientMessageId: `picture-${session.submitted.length}`,
      images: [{ mediaType, base64, name: 'original', width: 999, height: 999, path: '/never/read/this' }] } });
    assert.equal(reply.ok, true, JSON.stringify(reply.error));
    const ref = session.submitted.at(-1).images?.[0];
    assert.ok(ref, 'the backend receives ImageRef, not text alone');
    assert.deepEqual([ref.width, ref.height, ref.mediaType], [2, 3, mediaType], 'read from the bytes, not the wire');
    assert.deepEqual(Buffer.from(await ref.read()), Buffer.from(base64, 'base64'));
  }
  socket.close();
  const refs = session.submitted.flatMap(input => input.images);
  assert.deepEqual(Buffer.from(await refs[0].read()), pngBytes, 'queued input may read after its acceptance receipt');
  await hub.close(key);
  for (const ref of refs) await gone(ref);
});

test('image capabilities advertise the effective transport budget and enforce every backend limit', async t => {
  const { hub, key } = await setup(t);
  const effective = (await hub.capabilities(key)).images;
  assert.equal(effective.maxImageBytes, 2 * 1024 * 1024);
  assert.equal(effective.maxMessageImageBytes, 2 * 1024 * 1024);
  assert.equal(effective.maxImageDimension, limits.maxImageDimension);
  for (const [override, images, code] of [
    [{ maxImagesPerMessage: 1 }, [wireImage(), wireImage()], 'image-limit'],
    [{ maxImageBytes: pngBytes.length - 1 }, [wireImage()], 'image-too-large'],
    [{ maxMessageImageBytes: pngBytes.length }, [wireImage(), wireImage()], 'image-too-large'],
    [{ maxImageDimension: 2 }, [wireImage()], 'image-limit'],
    [{ maxImagePixels: 5 }, [wireImage()], 'image-limit'],
    [{ mediaTypes: ['image/jpeg'] }, [wireImage()], 'unsupported'],
  ]) {
    const state = await setup(t, { imageLimits: { ...limits, ...override } });
    await assert.rejects(state.hub.submit(state.key, { text: '', clientMessageId: 'limit', images }), { code });
    assert.equal(state.session.submitted.length, 0, 'failed admission never invokes the backend');
  }
});

test('wire image validation rejects malformed data before any submission', async t => {
  const { key, socket, session } = await setup(t);
  for (const images of [null, {}, [wireImage({ base64: 'not base64!' })], [wireImage({ base64: `data:image/png;base64,${PNG}` })],
    [wireImage({ base64: Buffer.from('plain text').toString('base64') })], [wireImage({ mediaType: 'image/jpeg' })],
    [wireImage({ name: 4 })], [null]]) {
    const reply = await socket.request({ op: 'submit', key, input: { text: '', clientMessageId: 'bad', images } });
    assert.equal(reply.ok, false);
    assert.equal(reply.error.code, 'bad-image');
  }
  const large = await socket.request({ op: 'submit', key, input: { text: '', clientMessageId: 'large',
    images: [wireImage({ base64: Buffer.alloc(2 * 1024 * 1024 + 1).toString('base64') })] } });
  assert.equal(large.error.code, 'image-too-large');
  assert.equal(session.submitted.length, 0);
});

test('unknown image support does not grant image input', async t => {
  const { hub, key, session } = await setup(t, { imageLimits: null });
  const images = await prepareImages([wireImage()], null);
  await assert.rejects(hub.submit(key, { text:'', clientMessageId:'none', images }), /does not accept images/);
  assert.equal(session.submitted.length,0);
});

test('refused input is cleaned immediately, but unknown delivery keeps its files until close', async t => {
  const refused = await setup(t, { submit: () => ({ accepted: false, dropped: true, reason: 'busy' }) });
  const refusal = await refused.hub.submit(refused.key, { text: '', clientMessageId: 'no', images: [wireImage()] });
  assert.equal(refusal.accepted, false);
  const refusedRef = refused.session.submitted[0].images?.[0];
  assert.ok(refusedRef);
  await gone(refusedRef);
  const uncertain = await setup(t, { submit: () => { throw new Error('delivery unknown'); } });
  await assert.rejects(uncertain.hub.submit(uncertain.key, { text: '', clientMessageId: 'maybe', images: [wireImage()] }), /delivery unknown/);
  const ref = uncertain.session.submitted[0].images?.[0];
  assert.ok(ref);
  assert.deepEqual(Buffer.from(await ref.read()), pngBytes);
  assert.equal(uncertain.session.submitted.length, 1, 'a failed receipt is not retried');
  await uncertain.hub.close(uncertain.key);
  await gone(ref);
});

test('image offsets survive a fresh attachment without reaching the harness', async t => {
  const { hub, key, socket, session } = await setup(t);
  const marks = [[0, 3], [3, 1]];
  const input = { text: '看图', clientMessageId: 'inline', images: marks.map(mark => wireImage({ mark })) };
  await socket.request({ op: 'submit', key, input });
  const sent = session.submitted[0];
  assert.equal(sent.text, '看图');
  assert.ok(sent.images.every(image => !('mark' in image)));
  session.emit([{ type: 'user.message', id: sent.clientMessageId, text: sent.text, images: sent.images, source: 'user' }]);
  const event = hub.attach(key, () => {}).events.find(e => e.type === 'user.message');
  assert.deepEqual(event.imageMarks, marks);
  assert.equal(event.images.length, 2);
});

for (const echoed of [undefined, []]) {
  test(`an echo of the input with ${echoed ? 'an empty images list' : 'no images'} still describes the staged ones`, async t => {
    const { hub, key, session } = await setup(t, { submit(input, session) {
      session.emit([{ type: 'user.message', id: input.clientMessageId, anchor: 'u', seq: 1, time: 1, source: 'user', text: input.text,
        ...(echoed ? { images: echoed } : {}), blocks: [{ type: 'text', text: input.text }] }]);
      return { accepted: true };
    } });
    await hub.submit(key, { text: '', clientMessageId: 'confirmed', images: [wireImage()] });
    const event = hub.attach(key, () => {}).events.find(e => e.type === 'user.message');
    assert.equal(event.id, 'confirmed');
    assert.deepEqual(Object.keys(event.images[0]).sort(), ['height', 'id', 'mediaType', 'name', 'width']);
    assert.deepEqual(Buffer.from(await (await hub.image(key, event.images[0].id)).read()), pngBytes);
    assert.equal(session.submitted.length, 1);
  });
}

test('backend disposal releases staging files even without a client close request', async t => {
  const { hub, key, session } = await setup(t);
  await hub.submit(key, { text: '', clientMessageId: 'end', images: [wireImage()] });
  const ref = session.submitted[0].images?.[0];
  assert.ok(ref);
  session.status = 'disposed';
  session.emit([{ type: 'session.status', status: 'disposed' }]);
  await hub.dispose();
  await gone(ref);
});

test('hub shutdown waits for an in-flight explicit close through backend disposal and image cleanup', async t => {
  const entered = Promise.withResolvers();
  const finish = Promise.withResolvers();
  const { hub, key, session } = await setup(t, { dispose: async () => { entered.resolve(); await finish.promise; } });
  await hub.submit(key, { text: '', clientMessageId: 'close-and-shutdown', images: [wireImage()] });
  const ref = session.submitted[0].images[0];
  const closing = hub.close(key);
  await entered.promise;
  let shutdownSettled = false;
  const shutdown = hub.dispose().then(() => { shutdownSettled = true; });
  try {
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(shutdownSettled, false, 'removal from the live map is not completion of disposal');
    assert.deepEqual(Buffer.from(await ref.read()), pngBytes, 'the backend still owns its accepted input while disposing');
  } finally {
    finish.resolve();
    await Promise.all([closing, shutdown]);
  }
  await gone(ref);
});

test('closing during asynchronous staging prevents a late backend invocation', async t => {
  const { hub, key, session } = await setup(t);
  const pending = hub.submit(key, { text: '', clientMessageId: 'closing', images: [wireImage()] });
  await hub.close(key);
  assert.equal((await pending).accepted, false);
  assert.equal(session.submitted.length, 0);
});

for (const image of [true, false, undefined]) {
  test('ACP respects negotiated support when promptCapabilities.image is ' + image, async t => {
    const directory = mkdtempSync(join(tmpdir(), 'agent-image-acp-'));
    const agent = join(directory, 'agent.cjs');
    writeFileSync(agent, `
  const rl = require('node:readline').createInterface({ input: process.stdin });
  const send = value => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...value }) + '\\n');
  rl.on('line', line => {
    const m = JSON.parse(line);
    if (m.method === 'initialize') return send({ id: m.id, result: { protocolVersion: 1, agentCapabilities: ${JSON.stringify(image === undefined ? {} : { promptCapabilities: { image } })} } });
    if (m.method === 'session/new') {
      send({ method: 'session/update', params: { sessionId: 'picture', update: {
        sessionUpdate: 'available_commands_update', availableCommands: [{name:'browser',description:'Browse'}] } } });
      return send({ id: m.id, result: { sessionId: 'picture' } });
    }
    if (m.method === 'session/prompt') {
      const images = m.params.prompt.filter(block => block.type === 'image');
      if (images.length === 1) return send({ id: m.id, error: { code: -32602, message: 'Provider refused the image' } });
      if (m.params.prompt[0]?.text !== '/browser look') return send({ id: m.id, error: { code: -32602, message: 'missing command' } });
      if (images.length !== 2 || images.some(image => image.data !== ${JSON.stringify(PNG)} || image.mimeType !== 'image/png')) return send({ id: m.id, error: { code: -32602, message: 'wrong image bytes' } });
      send({ method: 'session/update', params: { sessionId: 'picture', update: { sessionUpdate: 'agent_message_chunk', content: { type: 'text', text: 'image received' } } } });
      return send({ id: m.id, result: { stopReason: 'end_turn' } });
    }
  });
  `);
    const real = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
    const stub = id => ({ id, descriptor: { label: id } });
    const hub = new AgentHub({ dataRoot: directory, load: async () => ({ ...real,
      claudeBackend: stub('claude'), codexBackend: stub('codex'),
      ACP_PRESETS: [{ key: 'image', label: 'Image test', command: process.execPath, args: [agent] }],
    }) });
    t.after(async () => { await hub.dispose(); rmSync(directory, { recursive: true, force: true }); });
    const key = await hub.start({ backendId: 'image', target: { kind: 'create', cwd: directory } });
    if (!image) {
      assert.equal((await hub.capabilities(key)).images,null);
      await assert.rejects(hub.submit(key,{text:'/browser look', clientMessageId:'refuse',images:[wireImage()]}),/does not accept images/);
      return;
    }
    let settle;
    const ended = new Promise(resolve => { settle = resolve; });
    const timer = setTimeout(() => settle(false), 2000);
    hub.attach(key, message => {
      if (message.events?.some(event => event.type === 'turn.end')) settle(true);
    });
    const receipt = await hub.submit(key, { text: '/browser look', clientMessageId: 'image-1', images: Array.from({ length: 2 }, () => wireImage()) });
    assert.equal(receipt.accepted, true);
    try { assert.equal(await ended, true); } finally { clearTimeout(timer); }
    const events = hub.attach(key, () => {}).events;
    const user = events.find(event => event.type === 'user.message');
    assert.equal(user.id, 'image-1');
    assert.equal(user.images?.length, 2);
    assert.deepEqual(Buffer.from(await (await hub.image(key, user.images[0].id)).read()), pngBytes);
    assert.equal(JSON.stringify(events).includes(PNG), false);
    assert.ok(events.some(event => event.type === 'assistant.message' && event.blocks.some(block => block.text === 'image received')));

    const refused = new Promise(resolve => { settle = resolve; });
    await hub.submit(key, { text: 'reject', clientMessageId: 'image-2', images: [wireImage()] });
    const timeout = setTimeout(() => settle(false), 3000);
    try { assert.equal(await refused, true); } finally { clearTimeout(timeout); }
    const transcript = new Transcript();
    transcript.apply(hub.attach(key, () => {}));
    assert.ok(transcript.rows.some(row => row.kind === 'error' && row.text.includes('Provider refused the image')));
  });
}

test('native Codex fork includes the selected answer and its images and excludes subsequent turns', async t => {
  const {codexBackend} = await import('../agent-host/lib/vendor/agent-backends/agent-backends.mjs');
  const cwd = mkdtempSync(join(tmpdir(), 'pua-fork-'));
  const turns = [1, 2].map(i => ({id:'turn-'+i, status:'completed', items:[
    {type:'userMessage', id:'user-'+i, clientId:'client-'+i, content:[
      {type:'text', text:'same'}, {type:'image', url:'data:image/png;base64,'+PNG},
    ]},
    {type:'agentMessage', id:'reply-'+i, text:'same answer'},
  ]}));
  let branch;
  const rpc = {
    async call(method, args) {
      if (method === 'thread/resume') {
        const data = args.threadId === 'branch' ? branch : turns;
        return {model:'test-model', thread:{id:args.threadId, turns:data}, initialTurnsPage:{data:data.toReversed(), nextCursor:null}};
      }
      if (method === 'thread/fork') {
        assert.equal(args.lastTurnId, 'turn-1');
        branch = turns.slice(0, 1);
        return {thread:{id:'branch'}};
      }
      return {};
    },
    attach(){return ()=>{};}, onGlobalRequest(){}, onGlobal(){return ()=>{};},
  };
  const backend = {id:'codex', descriptor:{label:'Codex'}, open: target => codexBackend.open(target, {
    cwd, locale:()=> 'en', debug(){}, sharedCodex:async()=>({hub:rpc,release(){}}),
  }, {executable:{path:'codex',version:'0.180.0'},env:{HOME:cwd}})};
  const hub = new AgentHub({dataRoot:cwd, load:async()=>({codexBackend:backend,claudeBackend:{id:'claude'},ACP_PRESETS:[]})});
  t.after(async()=>{await hub.dispose();rmSync(cwd,{recursive:true,force:true});});
  const resume = sessionId => hub.start({backendId:'codex', target:{kind:'resume', sessionId, cwd}});
  await resume('thread');
  await assert.rejects(hub.organize('codex','thread',{action:'fork',value:'no',through:'client-1'}),{code:'reply-unavailable'});
  const row = await hub.organize('codex','thread',{action:'fork',value:'new',through:'turn-1#1'});
  const key = await resume(row.id);
  const messages = hub.attach(key,()=>{}).events.filter(e=>e.type.endsWith('.message'));
  assert.deepEqual(messages.map(e=>e.id ?? e.attemptId), ['client-1','turn-1#1']);
  assert.deepEqual(Buffer.from(await (await hub.image(key,messages[0].images[0].id)).read()),pngBytes);
});
