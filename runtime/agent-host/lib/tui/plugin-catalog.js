import { copyText } from './clipboard.js';
import { cancel, items } from './ui.js';

function distinguishSources(rows) {
  const sources = new Map();
  for (const row of rows) {
    if (!sources.has(row.value)) sources.set(row.value, row.source);
    else if (sources.get(row.value) !== row.source) sources.set(row.value, null);
  }
  return rows.map(row => sources.get(row.value) === null && row.source
    ? { ...row, label: row.label + ' · ' + row.source.slice(-6) } : row);
}

export async function pluginCatalog({ ui, link }, backend, scopes) {
  const title = backend.label + ' · Plugins';
  const request = catalog => link.call({ op: 'backend-plugin', backend: backend.id, action: 'list', catalog });
  let visible, selected, filter, local, localError, complete = false;
  let state = { rows: [], pluginCatalog: {}, loading: true };
  function show(rows, scope, error) {
    const installed = rows.filter(r => r.status !== 'available').length;
    const market = rows[0]?.marketplace;
    const pluginCatalog = { scope, installed, market: rows.every(r => r.marketplace === market) ? market : '' };
    state = { rows, pluginCatalog, loading: !complete, error };
    if (visible && ui.active?.id === visible)
      ui.send({ update: visible, sessionRows: rows, pluginCatalog, loading: !complete, error });
  }
  function loadLocal() {
    if (complete || !scopes.includes('local')) return;
    local ??= request('local').then(({ rows }) => {
      if (!complete) show(distinguishSources(rows), 'local');
    }, error => {
      localError = error.message;
      if (!complete) show([], undefined, 'Local list unavailable · loading full catalog…');
    });
    return local;
  }
  const timer = setTimeout(loadLocal, 2500);
  request('all').then(({ rows, warning }) => {
    complete = true;
    clearTimeout(timer);
    show(distinguishSources(rows), 'all', warning);
  }, async error => {
    clearTimeout(timer);
    if (!visible) return;
    await loadLocal();
    complete = true;
    show(state.rows, state.pluginCatalog.scope, [error.message, localError].filter(Boolean).join(' · '));
  });
  try {
    for (;;) {
      const index = selected && state.rows.findIndex(r => r.value === selected.value && r.source === selected.source);
      const pending = ui.ask({ title, ...state, value: filter, selected: index });
      visible = ui.active.id;
      const result = await pending;
      const row = result.plugin;
      selected = row;
      filter = result.filter;
      const detailTable = [
        ['Field', 'Value'], ['Plugin ID', row.value], ['Status', row.status],
        ['Version', row.version], ['Marketplace', row.marketplace], ['Source', row.source],
      ];
      try {
        const action = await ui.choose(row.label, items({ copy: 'Copy plugin ID', back: 'Back' }), '', { detailTable });
        if (action === 'copy') ui.notice(await copyText(ui, row.value, 'plugin ID'));
      } catch (err) {
        if (err !== cancel) throw err;
      }
    }
  } finally {
    clearTimeout(timer);
    visible = undefined;
  }
}
