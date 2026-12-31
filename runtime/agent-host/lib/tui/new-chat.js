import { compactPath, pickWorkspace } from './sessions.js';
import { cancel, option } from './ui.js';
import { effortLabel, english } from './labels.js';
import { applyChannelEffort } from './channel-effort.js';

function choose(ui, step, detail, options, current) {
  const model = step === 2;
  const rows = options.map(o => {
    const id = o.id ?? o.model ?? o;
    const label = english(o.label) || english(o.name) || id;
    return option(model ? label : effortLabel(id, label), id, english(o.description));
  });
  let selected = rows.findIndex(row => row.value === current);
  if (selected < 0) {
    rows.unshift(option(current || 'Provider default', current));
    selected = 0;
  }
  rows[selected].label = '✓ ' + rows[selected].label;
  for (const [i, row] of rows.entries()) if (i !== selected) row.label = '  ' + row.label;
  return ui.choose(model ? 'New chat · Model' : 'New chat · Effort', rows, detail, {
    chatStep: step, detailDivider: true, selected, placeholder: model ? 'Filter models' : 'Filter levels',
    hint: 'j/k move   Enter ' + (model ? 'next' : 'start chat') + '   Esc back   / filter',
  });
}

async function pickSettings(app, agent, candidate, detail) {
  const { key } = candidate;
  for (;;) {
    let { models } = candidate.capabilities;
    if (models?.options.length) {
      const choice = await choose(app.ui, 2, detail, models.options, models.current);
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
      const current = effort?.current ?? '';
      const choice = await choose(app.ui, 3, label ? detail + '  ›  ' + label : detail, levels, current);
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
  const detail = '  ' + app.host + ' · ' + agent.label;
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
      const cwd = await pickWorkspace(app, { detail, cursor });
      if (candidate?.cwd !== cwd) {
        await release();
        candidate = await app.call('open', { backend, feed: true, target: { kind: 'create', cwd } });
      }
      let channel;
      try {
        channel = await pickSettings(app, agent, candidate, detail + '  ›    ' + compactPath(cwd, app.link.info.home));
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
