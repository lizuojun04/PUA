import { stripVTControlCharacters } from 'node:util';
import { AgentError } from '../../errors.js';
import { cleanAgentDiagnostic } from '../../diagnostics.js';

function text(value) {
  return typeof value === 'string' ? cleanAgentDiagnostic(stripVTControlCharacters(value)).trim() : '';
}

async function list(read, market) {
  const { data: result, stderr } = await read(['list', '--json', '--available', ...(market ? ['--marketplace', market] : [])]);
  if (!Array.isArray(result?.installed) || !Array.isArray(result.available))
    throw new AgentError('plugin-failed', 'Invalid plugin catalog');
  const rows = [...result.installed, ...result.available].map(entry => {
    const value = text(entry?.pluginId);
    const name = text(entry?.name);
    if (!value || !name) throw new AgentError('plugin-failed', 'Invalid plugin entry');
    const { source } = entry;
    return {
      value, label: name.replace(/^(app-[a-f0-9]{8})[a-f0-9]{20}([a-f0-9]{4})$/i, '$1…$2'),
      marketplace: text(entry.marketplaceName),
      version: text(entry.version), source: text(source?.id ?? source?.path ?? source?.url ?? source?.source),
      status: entry.installed ? (entry.enabled ? 'enabled' : 'disabled') : 'available',
    };
  });
  const warning = /failed to list remote marketplace plugins/i.test(stderr)
    ? 'Remote marketplace unavailable · showing partial results' : undefined;
  return { rows, warning };
}

export const catalog = {
  all: read => list(read),
  async local(read) {
    const { data } = await read(['marketplace', 'list', '--json']);
    if (!Array.isArray(data?.marketplaces) || data.marketplaces.some(item => !text(item?.name)))
      throw new AgentError('plugin-failed', 'Invalid marketplace list');
    const rows = [];
    for (const { name } of data.marketplaces) {
      const result = await list(read, name);
      for (const row of result.rows) rows.push(row);
    }
    return { rows };
  },
};
