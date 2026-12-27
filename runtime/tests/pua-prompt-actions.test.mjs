import test from 'node:test';
import assert from 'node:assert/strict';
import { App } from '../agent-host/lib/tui/app.js';
import { Transcript } from '../agent-host/lib/tui/transcript.js';
import { pastePrompt, promptAction, promptFormats, promptMime } from '../agent-host/lib/tui/prompt-actions.js';
import { replyBoundary } from '../agent-host/lib/agents/fork.js';

const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
const gif = 'R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==';
const row = { kind: 'user', text: '前\n<&>后', imageMarks: [[3, 2], [3, 1]], imageRefs: ['a', 'b'] };
const app = { call: async (op, { imageId }) => {
  assert.equal(op, 'result-image');
  return imageId === 'a' ? png : gif;
} };

test('F1 copy carries actual images, plain text, escaped HTML and ordered prompt parts across hosts', async () => {
  const formats = await promptFormats(app, row);
  assert.equal(formats['text/plain'], '前[Image #2][Image #1]\n<&>后');
  assert.match(formats['text/html'], /data:image\/png;base64,.*data:image\/gif;base64,.*\n&lt;&amp;&gt;后/);
  const sent = [];
  const target = new App(packet => sent.push(packet));
  target.link = { alias: 'other' };
  pastePrompt(target, formats[promptMime]);
  assert.deepEqual(sent.map(p => p.insert ?? p.attachImage.base64), ['前', png, gif, '\n<&>后']);
  assert.throws(() => pastePrompt(target, '["partial",{"base64":"bad"}]'));
  assert.equal(sent.length, 4);
});

test('missing image keeps its slot while the remaining image can be pasted', async () => {
  const formats = await promptFormats({ call: async (_, { imageId }) => {
    if (imageId === 'a') throw Object.assign(Error('gone'), { code: 'not-found' });
    return png;
  } }, row);
  assert.equal(formats['text/plain'], '前[Image not found][Image #1]\n<&>后');
  assert.equal(formats['image/png'].toString('base64'), png);
  await assert.rejects(promptFormats({ call: async () => { throw Error('offline'); } }, row), /offline/);
});

test('F1 fork sends only the chosen reply identity and the viewer copies exactly the selected image', async () => {
  const log = new Transcript();
  log.apply({ events: [
    { type:'user.message', id:'u', text:row.text, images:[{id:'a'}, {id:'b'}], imageMarks:row.imageMarks },
    { type:'assistant.message', attemptId:'reply-one', text:'first' },
    { type:'user.message', id:'later', text:'later' },
    { type:'assistant.message', attemptId:'reply-two', text:'second' },
  ] });
  const steps = [1, 'copy', undefined];
  const view = { ...app, log, id:'chat', target:{ key:'codex/a', session:'a', agent:'codex', cwd:'/w' },
    notificationView:{terminal:true}, ui:{
      finish(){}, busy(){}, notice(){}, prompt:async () => 'Branch',
      view: async () => steps.shift(),
      ask:async ({write}) => { assert.deepEqual(write,{'image/gif':gif}); return {}; },
    } };
  await promptAction(view, { draft:'chat', prompt:0, choice:'images' });
  assert.deepEqual(steps, []);
  view.call = async (op, req) => {
    assert.equal(op, 'organize');
    assert.equal(req.through, 'reply-one');
    assert.equal(req.messages, undefined);
    return {id:'branch'};
  };
  view.open = async target => assert.equal(target.session, 'branch');
  await promptAction(view,{draft:'chat',prompt:0,choice:'fork'});
});

test('Host selects only a finished reply, ignoring nested tools, commentary and stopped or open turns', () => {
  const events = [
    {type:'turn.start'}, {type:'user.message',id:'u'}, {type:'assistant.message',attemptId:'step',text:'step'},
    {type:'assistant.message',attemptId:'last',text:'done'}, {type:'assistant.message',attemptId:'child',text:'nested',parentCallId:'tool'},
    {type:'turn.end'}, {type:'turn.start'}, {type:'assistant.message',attemptId:'stopped',text:'partial'},
    {type:'turn.end',reason:{kind:'interrupted'}}, {type:'turn.start'}, {type:'assistant.message',attemptId:'open',text:'partial'},
  ];
  for (const key of ['u','step','child','stopped','open','absent']) assert.throws(() => replyBoundary(events,key),{code:'reply-unavailable'});
  assert.equal(replyBoundary(events).reply.attemptId,'last');
  assert.deepEqual(replyBoundary(events,'last').events.map(e => e.id ?? e.attemptId),['u','step','last']);
});

test('F1 gallery skips missing photos, keeps later ones and reports an entirely missing prompt', async () => {
  const log = new Transcript();
  log.apply({events:[{type:'user.message', id:'u', text:'', images:[{id:'a'},{id:'b'}]}]});
  let shown;
  const view = {log, id:'chat', ui:{finish(){},view:async (_, load)=>{shown=await load();}},
    call: async (_, {imageId}) => {
      if (imageId==='a') throw Object.assign(Error('gone'),{code:'not-found'});
      return png;
    }};
  const action = () => promptAction(view,{draft:'chat',prompt:0,choice:'images'});
  await action();
  assert.equal(shown,png);
  log.pictures.delete('b');
  await assert.rejects(action(),/Image not found/);
});

test('F1 does not offer an in-progress, cancelled or stale reply as a fork boundary', async () => {
  const log = new Transcript();
  log.apply({events:[
    {type:'turn.start'}, {type:'user.message',id:'question',text:'ask'},
    {type:'assistant.message',attemptId:'first',text:'partial'},
  ]});
  assert.equal(log.replyRow(0).attemptId, undefined);
  log.apply({events:[{type:'turn.end',reason:{kind:'interrupted'}}]});
  assert.equal(log.replyRow(0).attemptId, undefined);
  const view = {id:'chat',log,ui:{
    choose:async (_, rows) => {
      assert.equal(rows.some(r=>r.value==='fork'),false);
      view.log=new Transcript();
      return 'prompt';
    },
    finish(){},
  }};
  await assert.rejects(promptAction(view,{draft:'chat',prompt:0}),/no longer available/);
});
