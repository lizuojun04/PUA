import { option } from './ui.js';
import { effortLabel } from './labels.js';

export async function applyChannelEffort(app, channelId, levels, requested) {
  const level = requested || await app.ui.choose(
    'Thinking effort',
    levels.map(id => option((app.caps?.effort?.current === id ? ' ' : ' ') + effortLabel(id, id), id)),
  );
  if (!levels.includes(level)) throw Error('Choose a supported level · ' + levels.join(', '));
  const caps = await app.call('capabilities');
  if (!caps.effort?.levels.some((o) => o.id === level)) {
    app.reloading = true;
    try {
      const { key } = await app.call('session-reload', { key: app.key, instanceId: app.log.instanceId, channelId });
      await app.open({ key });
    } finally {
      app.reloading = false;
    }
  }
  await app.call('effort', { effort: level });
  app.caps = await app.call('capabilities');
  app.log.metrics.effort = app.caps.effort?.current;
  app.header();
  if (app.log.metrics.effort !== level) throw Error('The agent did not confirm the selected thinking effort');
  app.ui.notice('Thinking effort · ' + level);
}
