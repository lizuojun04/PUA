export async function page({ term, cursor, limit, signal, get }) {
  const url = new URL('https://registry.modelcontextprotocol.io/v0.1/servers');
  url.search = new URLSearchParams({ limit, version: 'latest', ...(term && { search: term }), ...(cursor && { cursor }) });
  const data = await get(url, signal);
  if (!Array.isArray(data?.servers)) throw Error('mcp-directory-unavailable');
  return { items: data.servers.map(r => r.server), next: data.metadata?.nextCursor };
}

export function summary({ id, description, variants }) {
  return {
    id, description,
    packages: variants.filter(v => v.spec.identifier).map(({ kind, spec }) =>
      ({ kind, package: spec.identifier, version: spec.version })),
    urls: variants.filter(v => v.kind === 'streamable-http').map(v => v.label),
  };
}
