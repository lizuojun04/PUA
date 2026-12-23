export function officialAgy(app) {
  const backend = app.current;
  return backend?.id === 'acp:agy' && !backend.activeChannel && !backend.apiKey && !backend.maintenance;
}

// The CLI takes several seconds. Share one request across redraws on this Host.
function usage(app, refresh = false) {
  const { link } = app;
  let cache = link.agyUsage;
  if (cache?.pending || (!refresh && cache?.until > Date.now())) return cache;
  cache = link.agyUsage = { buckets: cache?.buckets || [] };
  cache.pending = app.call('agy-usage').then(buckets => {
    const now = Date.now();
    cache.buckets = buckets.filter(b => !(b.resetsAt <= now));
    cache.until = Math.min(now + 120000, ...cache.buckets.map(b => b.resetsAt ?? Infinity));
  }).catch(() => {
    cache.buckets = [];
    cache.until = Date.now() + 30000;
  }).finally(() => {
    delete cache.pending;
    if (app.link === link && !link.closed && officialAgy(app)) app.header();
  });
  return cache;
}

export function weeklyLimit(app) {
  if (!officialAgy(app)) return app.log.weekly?.resetsAt <= Date.now() ? undefined : app.log.weekly;
  const cache = usage(app);
  const weekly = cache.buckets.find(b => b.window === 'weekly' && !(b.resetsAt <= Date.now()));
  return weekly || { status: cache.pending ? 'Loading…' : cache.buckets.length ? 'See /usage' : 'Unavailable' };
}

export async function showUsage(app) {
  const { log, ui } = app;
  const data = { cost: log.cost, context: log.context };
  if (officialAgy(app)) {
    const cache = usage(app, true);
    await cache.pending;
    data.allowances = cache.buckets.length
      ? cache.buckets.map(({ group, window, left, resetsAt }) => ({
          group, window, remaining: left + '%', reset: resetsAt && new Date(resetsAt).toISOString(),
        }))
      : 'Usage unavailable. Check agy usage --json on this host.';
  }
  if (app.key && app.caps?.context) data.context = await app.call('context', { detail: 'full' });
  return ui.view('Usage', data, 'code:json');
}
