export function hasBackendUsage(app) {
  const backend = app.current;
  return backend?.features?.supportsUsage && !backend.activeChannel && !backend.apiKey && !backend.maintenance;
}

function usage(app, refresh = false) {
  const { link } = app;
  const usage = link.usage ??= new Map();
  let cache = usage.get(app.agent);
  if (cache?.pending || (!refresh && cache?.until > Date.now())) return cache;
  cache = { buckets: cache?.buckets || [] };
  usage.set(app.agent, cache);
  const read = app.call('harness-usage', { backend: app.agent, ...(refresh && { detail: 'full' }) });
  cache.pending = read.then(data => {
    const buckets = data.allowances ?? [];
    cache.context = data.contextUsage;
    cache.contextError = data.contextError;
    const now = Date.now();
    cache.buckets = buckets.filter(b => !(b.resetsAt <= now));
    cache.until = Math.min(now + 30000, ...cache.buckets.map(b => b.resetsAt ?? Infinity));
  }).catch(() => {
    cache.until = Date.now() + 30000;
  }).finally(() => {
    delete cache.pending;
    if (app.link === link && !link.closed && hasBackendUsage(app)) app.header();
  });
  return cache;
}

export function weeklyLimit(app) {
  if (!hasBackendUsage(app)) {
    const weekly = app.log.weekly ?? app.caps?.weekly;
    return weekly?.resetsAt <= Date.now() ? undefined : weekly;
  }
  if (app.key && app.log.weekly && !(app.log.weekly.resetsAt <= Date.now())) return app.log.weekly;
  const cache = usage(app);
  const weekly = cache.buckets.find(b => b.window === 'weekly' && !(b.resetsAt <= Date.now()));
  return weekly || { status: cache.pending ? 'Loading…' : cache.buckets.length ? 'See /usage' : 'Unavailable' };
}

export async function showUsage(app) {
  const { log, ui } = app;
  const data = { weekly: weeklyLimit(app), context: log.context ?? app.caps?.contextUsage, cost: log.cost };
  if (hasBackendUsage(app)) {
    const cache = usage(app, true);
    await cache.pending;
    data.weekly = weeklyLimit(app);
    data.allowances = cache.buckets.length
      ? cache.buckets.map(({ group, window, left, resetsAt }) => ({
          group, window, remaining: left + '%', reset: resetsAt && new Date(resetsAt).toISOString(),
        }))
      : 'Usage unavailable. Check the agent on this host.';
    data.context = cache.context ?? data.context;
    if (cache.contextError) data.contextError = 'Detailed context unavailable';
  } else if (app.key) {
    const usage = await app.call('harness-usage', { detail: 'full' });
    data.context = usage.contextUsage ?? data.context;
    if (usage.contextError) data.contextError = 'Detailed context unavailable';
    data.weekly = usage.weekly ?? data.weekly;
  }
  return ui.view('Usage', data, 'code:json');
}
