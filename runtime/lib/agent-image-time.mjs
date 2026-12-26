// Event clocks can be synthesized at replay. Keep the native date separate
// so an undated attachment never acquires the date the session was reopened.
export function withImageTime(bundle) {
  let source = Buffer.from(bundle).toString('utf8');
  const replace = (from, to) => {
    if (!source.includes(from)) throw Error('Review native attachment times: ' + from);
    source = source.replace(from, to);
  };
  replace('function itemEvents(item, phase, ctx, time) {', `function itemEvents(item, phase, ctx, time, startedAt) {
  const imageDate = startedAt > 0 ? { imageTime: startedAt * 1000 } : {};`);
  for (const suffix of ['\n      });', ',\n      ...result.errorText']) {
    replace('...images.length === 0 ? {} : { images }' + suffix,
      '...images.length === 0 ? {} : { images, ...imageDate }' + suffix);
  }
  for (const phase of ['started', 'completed']) {
    replace(`itemEvents(item, "${phase}", ctx, start)`, `itemEvents(item, "${phase}", ctx, start, startedAt)`);
  }
  replace('function createLiveTranslator(ctx, settings, sandboxAvailable) {', '$&\n  let imageTurn;');
  replace('case NOTIFY.turnStarted: {\n        const id = str3(rec4(params.turn)?.id);',
    '$&\n        imageTurn = { id, startedAt: num3(params.turn?.startedAt) };');
  replace('itemEvents(item, method === NOTIFY.itemStarted ? "started" : "completed", ctx, now2)',
    'itemEvents(item, method === NOTIFY.itemStarted ? "started" : "completed", ctx, now2, turnId && turnId === imageTurn?.id ? imageTurn.startedAt : undefined)');
  replace('out.push(...translator.translate({ type: "command_lifecycle", command_uuid: uuid, state: "started" }));',
    `for (const event of translator.translate({ type: "command_lifecycle", command_uuid: uuid, state: "started" })) {
          const imageTime = event.images && Date.parse(message.timestamp);
          out.push(imageTime > 0 ? { ...event, imageTime } : event);
        }`);
  return Buffer.from(source);
}
