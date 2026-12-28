import { packageSettings, valid } from './mcp-packages.js';

const terms = new Map(Object.entries({
  小红书: 'xiaohongshu', 飞书: 'feishu', 微信: 'wechat', 钉钉: 'dingtalk',
  腾讯会议: 'tencent-meeting', 企业微信: 'wecom', 腾讯文档: 'tencent-docs',
}));
export const searchTerm = value => terms.get(value.trim()) ?? value.trim();
const text = s => typeof s === 'string' ? s.trim() : '';
const rows = a => Array.isArray(a) ? a.filter(v => v && typeof v === 'object') : [];
const placeholder = /\{([\w.-]+)\}/g;

function supported(kind, spec) {
  if (kind === 'streamable-http') {
    if (typeof spec.url !== 'string' || !URL.canParse(spec.url)) return false;
    const url = new URL(spec.url);
    return url.protocol === 'https:' && !url.username && !url.password && !url.hostname.includes('{');
  }
  if (!['npm','pypi'].includes(kind) || !valid(kind, spec.identifier, spec.version)) return false;
  if (rows(spec.packageArguments).some(a => a.type === 'named' && !text(a.name))) return false;
  if (spec.transport && spec.transport.type !== 'stdio' || spec.runtimeArguments?.length) return false;
  const registry = kind === 'npm' ? 'registry.npmjs.org' : 'pypi.org';
  if (spec.registryBaseUrl && (!URL.canParse(spec.registryBaseUrl) || new URL(spec.registryBaseUrl).hostname !== registry)) return false;
  return rows(spec.environmentVariables).every(({name}) => /^[A-Za-z_]\w*$/.test(name) &&
    !/^(PATH$|HOME$|LD_|NODE_|PYTHON|NPM_|BASH_ENV$|ENV$)/i.test(name));
}

const key = (item, i) => text(item.name) || 'arg-' + (i + 1);
function fieldsFor(spec, args, params) {
  const fields = Object.create(null);
  function variables(value, item) {
    for (const [, name] of value.matchAll(placeholder))
      fields[name] = { ...item, ...item.variables?.[name], isRequired: true };
  }
  variables(text(spec.url), spec);
  [...args, ...params].forEach((item, i) => {
    if (text(item.value)) variables(item.value, item);
    else if (item.type !== 'named' || !item.isRequired || 'placeholder' in item || 'format' in item || 'default' in item)
      fields[key(item, i)] = item;
  });
  return Object.fromEntries(Object.entries(fields).map(([name, item]) => [name, {
    description: text(item.description), placeholder: text(item.placeholder),
    isRequired: !!item.isRequired, isSecret: !!item.isSecret || /secret|password|token|key|authorization/i.test(name),
  }]));
}

export async function directoryVariant({kind, spec}, values) {
  const remote = kind === 'streamable-http';
  const label = text(spec.url) || [text(spec.identifier), text(spec.version)].filter(Boolean).join('@');
  const variant = { kind, label, supported: supported(kind, spec), spec };
  if (!variant.supported) {
    if (values) throw Error('mcp-unsupported');
    return variant;
  }
  const args = rows(spec.packageArguments);
  const params = rows(remote ? spec.headers : spec.environmentVariables);
  const fields = fieldsFor(spec, args, params);
  if (values && Object.entries(fields).some(([name, field]) => field.isRequired && !text(values[name])))
    throw Error('mcp-required');
  const input = name => values && Object.hasOwn(values, name) ? text(values[name]) : '';
  const value = (item, i) => text(item.value) ? item.value.replace(placeholder, (_, k) => input(k)) : input(key(item, i));
  const env = Object.fromEntries(params.map((item, i) => [item.name, value(item, args.length + i)]).filter(([k,v]) => k && v));
  let settings;
  if (remote) {
    const url = spec.url.replace(placeholder, (_, k) => encodeURIComponent(input(k)));
    if (values && !supported(kind, {url})) throw Error('mcp-invalid');
    settings = { transport: 'streamable-http', url, headers: env };
  } else {
    const argv = args.flatMap((item, i) => {
      const v = value(item, i);
      if (!v && !item.isRequired) return [];
      return [...(item.type === 'named' ? [item.name] : []), ...(v ? [v] : [])];
    });
    settings = { ...await packageSettings({ kind, name: spec.identifier, version: spec.version, args: argv }), env };
  }
  return values ? settings : { ...variant, fields, preview: settings };
}

async function get(url, signal) {
  const timeout = AbortSignal.timeout(20000);
  try {
    const response = await fetch(url, { signal: signal ? AbortSignal.any([signal, timeout]) : timeout });
    if (response.status === 404) return null;
    if (response.ok) return await response.json();
  } catch {
    signal?.throwIfAborted();
  }
  throw Error('mcp-directory-unavailable');
}

export function npmCompatible(metadata, cpu = process.arch) {
  const accepts = (spec, target) => {
    const names = Array.isArray(spec) ? spec.filter(x => typeof x === 'string') : typeof spec === 'string' ? [spec] : [];
    return !names.includes('!' + target) &&
      (names.every(name => name.startsWith('!')) || names.includes('any') || names.includes(target));
  };
  return (typeof metadata?.bin === 'string' ? !!metadata.bin : !!metadata?.bin &&
    typeof metadata.bin === 'object' && Object.keys(metadata.bin).length > 0) && accepts(metadata.os, 'linux') &&
    accepts(metadata.cpu, cpu) && accepts(metadata.libc, 'glibc');
}

export async function npmSupport({identifier: name, version}) {
  if (!valid('npm', name, version)) throw Error('mcp-invalid');
  return { supported: npmCompatible(await get('https://registry.npmjs.org/' + encodeURIComponent(name) + '/' + version)) };
}

export async function directoryPage({source, search = '', cursor}, signal, limit = 30) {
  const term = searchTerm(search);
  const npm = source === 'npm';
  if (!npm && source !== 'registry') throw Error('mcp-invalid');
  const url = new URL(npm ? 'https://registry.npmjs.org/-/v1/search' : 'https://registry.modelcontextprotocol.io/v0.1/servers');
  const from = Number(cursor ?? 0);
  url.search = new URLSearchParams(npm
    ? { text: term ? term + ' mcp' : 'keywords:mcp', size: limit, from }
    : { limit, version: 'latest', ...(term && { search: term }), ...(cursor && { cursor }) });
  const data = await get(url, signal);
  if (!data) throw Error('mcp-directory-unavailable');
  const objects = rows(data.objects);
  const items = npm ? objects.map(({package: p}) => p && ({
    name: p.name, description: p.description, websiteUrl: p.links?.homepage, repository: { url: p.links?.repository },
    title: p.name, packages: [{registryType:'npm', identifier:p.name, version:p.version}],
  })) : rows(data.servers).map(r => r.server);
  const entries = await Promise.all(items.filter(s => text(s?.name)).map(async s => ({
    id: s.name, title: text(s.title) || s.name.split('/').at(-1), description: text(s.description),
    homepage: text(s.websiteUrl), repository: text(s.repository?.url), icons: rows(s.icons),
    variants: await Promise.all([
      ...rows(s.remotes).map(spec => directoryVariant({kind: text(spec.type), spec})),
      ...rows(s.packages).map(spec => directoryVariant({kind: text(spec.registryType), spec})),
    ]),
  })));
  const next = npm ? objects.length && from + objects.length < data.total && String(from + objects.length)
    : text(data.metadata?.nextCursor);
  return { entries, next: next && next !== cursor ? next : null };
}
