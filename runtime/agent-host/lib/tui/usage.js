export function officialAgy(app) {
  const backend = app.current;
  return backend?.id === 'acp:agy' && !backend.activeChannel && !backend.apiKey && !backend.maintenance;
}

function usage(app, refresh = false) {
  const { link } = app;
  let cache = link.agyUsage;
  if (cache?.pending || (!refresh && cache?.until > Date.now())) return cache;
  cache = link.agyUsage = { buckets: cache?.buckets || [] };
  const read = app.key && !refresh
    ? app.call('harness-usage').then(data => data.allowances ?? [])
    : app.call('agy-usage', refresh ? { refresh: true } : {});
  cache.pending = read.then(buckets => {
    const now = Date.now();
    cache.buckets = buckets.filter(b => !(b.resetsAt <= now));
    cache.until = Math.min(now + 30000, ...cache.buckets.map(b => b.resetsAt ?? Infinity));
  }).catch(() => {
    cache.until = Date.now() + 30000;
  }).finally(() => {
    delete cache.pending;
    if (app.link === link && !link.closed && officialAgy(app)) app.header();
  });
  return cache;
}

export function refreshUsage(app, finished = false) {
  if (officialAgy(app)) {
    if (finished) {
      if (app.link.agyUsage) app.link.agyUsage.until = 0;
      usage(app);
    }
    return;
  }
  if (app.agent !== 'codex' || !app.key || app.current?.activeChannel || app.current?.apiKey) return;
  const log = app.log;
  if (finished || !log.nextLimitsRead) {
    log.nextLimitsRead = Date.now() + 30000;
    return;
  }
  if (Date.now() < log.nextLimitsRead) return;
  log.nextLimitsRead = Date.now() + 30000;
  void app.call('harness-usage').catch(() => {});
}

export function weeklyLimit(app) {
  if (!officialAgy(app)) {
    const weekly = app.log.weekly ?? app.caps?.weekly;
    return weekly?.resetsAt <= Date.now() ? undefined : weekly;
  }
  const cache = usage(app);
  const weekly = cache.buckets.find(b => b.window === 'weekly' && !(b.resetsAt <= Date.now()));
  return weekly || { status: cache.pending ? 'Loading…' : cache.buckets.length ? 'See /usage' : 'Unavailable' };
}

export async function showUsage(app) {
  const { log, ui } = app;
  const data = { weekly: weeklyLimit(app), context: log.context ?? app.caps?.contextUsage, cost: log.cost };
  if (officialAgy(app)) {
    const cache = usage(app, true);
    await cache.pending;
    data.weekly = weeklyLimit(app);
    data.allowances = cache.buckets.length
      ? cache.buckets.map(({ group, window, left, resetsAt }) => ({
          group, window, remaining: left + '%', reset: resetsAt && new Date(resetsAt).toISOString(),
        }))
      : 'Usage unavailable. Check agy usage --json on this host.';
    if (app.key && app.caps?.context) data.context = await app.call('context', { detail: 'full' });
  } else if (app.key) {
    const usage = await app.call('harness-usage', { detail: 'full' });
    data.context = usage.contextUsage ?? data.context;
    if (usage.contextError) data.contextError = 'Detailed context unavailable';
    data.weekly = usage.weekly ?? data.weekly;
  }
  return ui.view('Usage', data, 'code:json');
}
