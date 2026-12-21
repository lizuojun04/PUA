import { option } from './ui.js';

// Declaring provider support doesn't select a level in a running DSH process.
export async function applyChannelEffort(app, channelId, levels, requested) {
  const level =
    requested ||
    (levels.length === 1
      ? levels[0]
      : await app.ui.choose(
          'Thinking effort',
          levels.map((id) => option(id, id)),
        ));
  if (!levels.includes(level)) throw Error('Choose a supported level · ' + levels.join(', '));
  const caps = await app.call('capabilities');
  if (!caps.effort?.levels.some((o) => o.id === level)) {
    const model = caps.models?.current;
    app.reloading = true;
    try {
      const { key } = await app.call('dsh-reload', { key: app.key, instanceId: app.log.instanceId, channelId });
      await app.open({ key });
    } catch (e) {
      if (e.code === 'unknown-op') throw Error('Update PUA Host or start a new DSH chat to apply these levels');
      throw e;
    } finally {
      app.reloading = false;
    }
    if (model && app.caps.models?.current !== model) await app.call('model', { model });
  }
  await app.call('effort', { effort: level });
  app.caps = await app.call('capabilities');
  app.log.metrics.effort = app.caps.effort?.current;
  app.header();
  if (app.log.metrics.effort !== level) throw Error('DSH did not confirm the selected thinking effort');
  app.ui.notice('Thinking effort · ' + level);
}
