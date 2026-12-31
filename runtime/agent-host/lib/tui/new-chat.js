import { compactPath, pickWorkspace } from './sessions.js';
import { cancel, option } from './ui.js';
import { effortLabel, english } from './labels.js';
import { applyChannelEffort } from './channel-effort.js';

function choose(ui, step, chatContext, options, current, defaultEffort) {
  const model = step === 2;
  const rows = options.map(o => {
    const id = o.id ?? o.model ?? o;
    const label = english(o.label) || english(o.name) || id;
    const description = english(o.description);
    const detail = id === defaultEffort ? ['Default', description].filter(Boolean).join(' · ') : description;
    return option(model ? label : effortLabel(id, label), id, detail);
  });
  let selected = rows.findIndex(row => row.value === current);
  if (selected < 0) {
    rows.unshift(option(current || 'Provider default', current));
    selected = 0;
  }
  return ui.choose(model ? 'New chat · Model' : 'New chat · Effort', rows, '', {
    chatStep: step, chatContext, detailDivider: true, selected, placeholder: model ? 'Filter models' : undefined,
    hint: model ? 'j/k move    Enter next    Esc back    / filter' : 'j/k move    Enter start chat    Esc back',
  });
}

async function pickSettings(app, agent, candidate, context) {
  const { key } = candidate;
  for (;;) {
    let { models } = candidate.capabilities;
    if (models?.options.length) {
      const choice = await choose(app.ui, 2, context, models.options, models.current);
      if (choice !== models.current) {
        await app.call('model', { key, model: choice });
        candidate.capabilities = await app.call('capabilities', { key });
        models = candidate.capabilities.models;
      }
    }
    const model = models?.current;
    const selected = models?.options.find(o => (o.id ?? o.model ?? o) === model);
    const label = selected?.label || selected?.name || model;
    const effort = candidate.capabilities.effort;
    let levels = effort?.levels;
    let channelId;
    if (!levels?.length && agent.activeChannel && agent.features?.channelEffortLevels?.length) {
      channelId = agent.activeChannel.id;
      const { channels } = await app.call('channels');
      levels = channels.find(c => c.id === channelId)?.channelEfforts?.[label];
    }
    if (!levels?.length) return;
    try {
      const defaultEffort = effort?.defaultEffort;
      const current = effort?.current ?? (levels.some(level => (level.id ?? level) === defaultEffort) ? defaultEffort : '');
      const choice = await choose(app.ui, 3, { ...context, model: label }, levels, current, defaultEffort);
      if (choice !== current) {
        if (channelId) return { channelId, levels, choice };
        await app.call('effort', { key, effort: choice });
      }
      return;
    } catch (error) {
      if (error !== cancel || !models?.options.length) throw error;
    }
  }
}

export async function startChat(app, backend) {
  const agent = app.agents.find(a => a.id === backend);
  const context = { host: app.host, agent: agent.label };
  const cursor = {};
  let candidate;
  async function release() {
    if (!candidate) return;
    const { key, instanceId } = candidate;
    candidate = undefined;
    await app.call('release-idle', { key, instanceId, ifUnused: true });
  }
  try {
    for (;;) {
      const cwd = await pickWorkspace(app, { context, cursor });
      if (candidate?.cwd !== cwd) {
        await release();
        candidate = await app.call('open', { backend, feed: true, target: { kind: 'create', cwd } });
      }
      let channel;
      try {
        channel = await pickSettings(app, agent, candidate, { ...context, workspace: compactPath(cwd, app.link.info.home) });
      } catch (error) {
        if (error === cancel) continue;
        throw error;
      }
      await app.open({ agent: backend, key: candidate.key, cwd, fresh: true });
      candidate = undefined;
      if (channel) await applyChannelEffort(app, channel.channelId, channel.levels, channel.choice);
      return;
    }
  } finally {
    await release();
  }
}
