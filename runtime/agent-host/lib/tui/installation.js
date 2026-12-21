import { cleanAgentDiagnostic } from '../agents/diagnostics.js';
import { cancel } from './ui.js';

// The Host owns the install. Closing this page only detaches its observer.
export async function installation(app, label, run, remove = false) {
  const { ui, host } = app;
  const action = remove ? 'Uninstall' : 'Install';
  const progress = { stage: remove ? 'Uninstalling' : 'Preparing', detail: host, step: 0 };
  const closed = ui.ask({ title: action + ' · ' + label, progress: { ...progress } });
  const id = ui.active.id;
  const paint = () => {
    if (ui.active?.id === id) ui.send({ update: id, progress: { ...progress } });
    else if (progress.done) ui.notice(label + ' · ' + progress.stage + ' · ' + progress.detail);
  };
  const report = ({ stage, manager, text, received, total }) => {
    progress.stage =
      {
        starting: 'Starting',
        output: 'Installing',
        retrying: 'Retrying with mirror',
        complete: 'Checking installation',
        rescan: 'Refreshing agents',
        failed: 'Checking failure',
      }[stage] || stage;
    if (stage === 'rescan' || stage === 'complete') progress.step = 2;
    else if (stage !== 'failed') progress.step = Math.max(progress.step, 1);
    if (manager) progress.manager = manager;
    if (text) progress.detail = cleanAgentDiagnostic(text);
    // Older agy installers report MiB in output lines. npm has no total.
    const sizes = text?.match(/(\d+)\/(\d+) MB/);
    if (sizes && total === undefined) [, received, total] = sizes.map(Number);
    if (total > 0 && received >= 0) {
      progress.stage = 'Downloading';
      progress.percent = Math.min(100, Math.floor((received * 100) / total));
    }
    paint();
  };
  async function execute() {
    try {
      const result = await run(report);
      if (result?.ok === false) throw Error(result.tail?.join('\n') || action + ' failed on ' + host);
      Object.assign(progress, { stage: remove ? 'Uninstalled' : 'Installed', detail: host, percent: 100 });
    } catch (e) {
      progress.stage = remove ? 'Uninstall failed' : 'Installation failed';
      progress.failed = true;
      delete progress.percent;
      progress.detail = cleanAgentDiagnostic(e.message);
    }
    progress.done = true;
    paint();
  }
  void execute();
  try {
    await closed;
  } catch (e) {
    if (e === cancel && !progress.done)
      ui.notice(label + ' · ' + (remove ? 'Uninstall' : 'Installation') + ' continues on ' + host);
    throw e;
  }
  // Both Enter and Esc return to the initiating row, including after a rescan.
  throw cancel;
}
