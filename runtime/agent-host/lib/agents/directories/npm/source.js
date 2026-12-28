export async function page({ term, cursor, limit, signal, get }) {
  const from = Number(cursor ?? 0);
  if (!Number.isSafeInteger(from) || from < 0) throw Error('mcp-invalid');
  const url = new URL('https://registry.npmjs.org/-/v1/search');
  url.search = new URLSearchParams({ text: term ? term + ' mcp' : 'keywords:mcp', size: limit, from });
  const data = await get(url, signal);
  if (!Array.isArray(data?.objects)) throw Error('mcp-directory-unavailable');
  const items = data.objects.map(({ package: p }) => p && ({
    name: p.name, description: p.description, websiteUrl: p.links?.homepage, repository: { url: p.links?.repository },
    title: p.name, packages: [{ registryType: 'npm', identifier: p.name, version: p.version }],
  }));
  return { items, next: items.length && from + items.length < data.total ? String(from + items.length) : null };
}

export function summary({ id, description, variants }) {
  return { package: id, version: variants[0].spec.version, description };
}
