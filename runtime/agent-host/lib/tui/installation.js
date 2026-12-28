import { cleanAgentDiagnostic } from '../agents/diagnostics.js';
import { cancel } from './ui.js';

export async function installation(app, label, run, action = 'Install', refresh) {
  const { ui, host } = app;
  const start = performance.now();
  const progress = { stage: action === 'Uninstall' ? 'Uninstalling' : 'Preparing', detail: host, step: 0 };
  const closed = ui.ask({ title: action + ' · ' + label, progress: { ...progress } });
  const id = ui.active.id;
  const paint = () => {
    if (ui.active?.id === id) ui.send({ update: id, progress: { ...progress } });
    else if (progress.done) ui.notice(label + ' · ' + progress.stage + ' · ' + progress.detail);
  };
  const finish = (ok, text, durationMs = Math.floor(performance.now() - start)) => {
    if (progress.done) return;
    progress.done = true;
    progress.durationMs = durationMs;
    if (ok) {
      progress.stage = { Update: 'Updated', Reload: 'Reloaded', Install: 'Installed', Uninstall: 'Uninstalled' }[action];
      progress.detail = host;
      progress.percent = 100;
    } else {
      progress.stage = action === 'Install' ? 'Installation failed' : action + ' failed';
      progress.failed = true;
      delete progress.percent;
      progress.detail = cleanAgentDiagnostic(text || action + ' failed on ' + host);
    }
    paint();
  };
  const report = ({ stage, manager, text, received, total, ok, durationMs }) => {
    if (progress.done) return;
    if (stage === 'finished') return finish(ok, text, durationMs);
    progress.stage =
      {
        starting: 'Starting',
        output: 'Installing',
        retrying: 'Retrying with mirror',
        complete: 'Checking installation',
        synchronizing: 'Synchronizing daemon',
        restoring: 'Restoring sessions',
        failed: 'Checking failure',
      }[stage] || stage;
    if (stage === 'complete') progress.step = 2;
    else if (stage !== 'failed') progress.step = Math.max(progress.step, 1);
    if (manager) progress.manager = manager;
    if (text) progress.detail = cleanAgentDiagnostic(text);
    const sizes = text?.match(/(\d+)\/(\d+) MB/);
    if (sizes && total === undefined) [, received, total] = sizes.map(Number);
    if (total > 0 && received >= 0) {
      progress.stage = 'Downloading';
      progress.percent = Math.min(99, Math.floor((received * 100) / total));
    }
    paint();
  };
  async function execute() {
    try {
      const result = await run(report);
      finish(result?.ok !== false, result?.tail?.join('\n'));
    } catch (e) {
      finish(false, e.message);
    }
    if (refresh && !progress.failed) {
      try {
        await refresh();
      } catch (e) {
        ui.notice('Refresh failed on ' + host + ' · ' + cleanAgentDiagnostic(e.message));
      }
    }
  }
  void execute();
  try {
    await closed;
  } catch (e) {
    if (e === cancel && !progress.done)
      ui.notice(label + ' · ' + (action === 'Install' ? 'Installation' : action) + ' continues on ' + host);
    throw e;
  }
  throw cancel;
}
