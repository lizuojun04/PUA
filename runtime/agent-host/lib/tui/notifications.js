import { grouped, option } from './ui.js';
import { kittyNotification } from '../notifications/delivery.js';
import { choices } from '../notifications/service.js';

const delivery = {
  enabled: 'Notifications', condition: 'When', method: 'Delivery',
};
const events = {
  complete: 'Turn completed', failure: 'Failures', approval: 'Approvals and plans',
  question: 'Queued questions', tasks: 'Background tasks', maintenance: 'Installs and updates',
  auth: 'Sign-in', usage: 'Usage limits', context: 'Low context', connection: 'SSH connections',
  stall: 'Stalls and retries', updates: 'Available updates', transfers: 'Long commands and transfers',
};
const content = {
  workspace: 'Show workspace', title: 'Show session title', duration: 'Show duration', preview: 'Preview questions',
};

const labels = { ...delivery, ...events, ...content };

export async function notificationSettings(app) {
  const local = await app.connection('');
  const request = (changes) => local.call({ op: 'notifications', action: 'settings', changes });
  const cursor = {};
  for (;;) {
    const values = await request();
    const options = group => Object.entries(group).map(([key, label]) =>
      option(label, key, choices[key] ? values[key] : values[key] ? 'On' : 'Off'));
    const rows = grouped([...options(delivery), option('Send test notification', 'test')], options(events), options(content));
    const key = await app.ui.choose('Notifications', rows, 'This desktop · all connected hosts', { cursor });
    if (key === 'test') {
      const { via } = await local.call({ op: 'notifications', action: 'test' });
      app.ui.notice('Test sent · ' + via);
      continue;
    }
    const value = choices[key] ? await app.ui.choose(labels[key], choices[key].map(v =>
      option(v === values[key] ? '✓ ' + v : '  ' + v, v))) : !values[key];
    await request({ [key]: value });
  }
}

export function syncNotifications(app) {
  const local = app.links.get('');
  if (!local || local.closed || !app.link || !app.notificationView) return;
  const view = { ...app.notificationView, ssh: !!process.env.SSH_CONNECTION, alias: app.link.alias, key: app.key };
  const signature = JSON.stringify(view);
  if (signature === local.notificationState) return;
  local.notificationState = signature;
  local.notification = frame => {
    if (frame.op === 'notification-error') {
      if (!local.deliveryError) app.ui.notice('Notifications unavailable · check Settings → Notifications');
      local.deliveryError = true;
    } else if (frame.op === 'notification-open') {
      if (app.ui.active && app.key === frame.key && app.link.alias === frame.host) return;
      void app.input({ action: 'recent', value: { host: frame.host, key: frame.key } });
    } else if (/^pua-[a-f0-9-]+$/.test(frame.token)) {
      app.ui.send({ terminalNotification: kittyNotification(frame.token, frame.notice, !!process.env.TMUX) });
    }
  };
  void local.call({ op: 'notifications', action: 'client', ...view }).catch(() => {
    local.notificationState = undefined;
  });
}
