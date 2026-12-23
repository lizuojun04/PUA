import dns from 'node:dns';
import fs from 'node:fs';
import { performance } from 'node:perf_hooks';
import { dirname } from 'node:path';
import { isIP } from 'node:net';
import { networkInterfaces } from 'node:os';
import { promisify } from 'node:util';
import { domainToASCII } from 'node:url';
import { syncBuiltinESMExports } from 'node:module';

const nativeLookup = dns.lookup;
const nativePromiseLookup = dns.promises.lookup;
const NOT_FOUND = new Set(['ENODATA', 'ENOTFOUND']);
const VALID_HINTS = (dns.ADDRCONFIG || 0) | (dns.V4MAPPED || 0) | (dns.ALL || 0);
const VALID_ORDERS = new Set(['ipv4first', 'ipv6first', 'verbatim']);
const DNS_CACHE_MAX = 256;
const DNS_CACHE_MIN_TTL_MS = 1_000;
const DNS_CACHE_MAX_TTL_MS = 60_000;
const IFACE_CACHE_TTL_MS = 2_000;
const normalizeHost = (name) => name.toLowerCase().replace(/\.$/, '');

function fastValidateOptions(options, isPromise) {
  if (options === undefined) return { family: 0, hints: 0, all: false, verbatim: undefined, order: undefined };
  if (typeof options === 'number') {
    if (options === 0 || options === 4 || options === 6) {
      return { family: options, hints: 0, all: false, verbatim: undefined, order: undefined };
    }
    return null;
  }
  if (typeof options !== 'object' || options === null || Array.isArray(options)) return null;
  const { family, hints, all, verbatim, order } = options;
  let fam = 0;
  if (family === undefined || family === 0) fam = 0;
  else if (family === 4 || family === 6) fam = family;
  else if (!isPromise && (family === 'IPv4' || family === 'IPv6')) fam = family === 'IPv4' ? 4 : 6;
  else return null;
  if (hints !== undefined && (typeof hints !== 'number' || !Number.isInteger(hints) || hints !== (hints & VALID_HINTS))) return null;
  if (all !== undefined && typeof all !== 'boolean') return null;
  if (verbatim !== undefined && typeof verbatim !== 'boolean') return null;
  if (order !== undefined && (typeof order !== 'string' || !VALID_ORDERS.has(order))) return null;
  if (order !== undefined && verbatim !== undefined) return null;
  return { family: fam, hints: hints ?? 0, all: all ?? false, verbatim, order };
}

export function readDnsConfig(resolvText, hostsText = '') {
  const servers = [];
  for (const line of resolvText.split(/\r?\n/u)) {
    const match = /^\s*nameserver\s+(\S+)/u.exec(line.replace(/[#;].*$/u, ''));
    if (match && !servers.includes(match[1])) servers.push(match[1]);
  }
  if (!servers.length) throw new Error('direct DNS: resolv.conf has no nameserver');
  const hosts = new Map();
  for (const line of hostsText.split(/\r?\n/u)) {
    const [address, ...names] = line.replace(/#.*/u, '').trim().split(/\s+/u);
    const family = isIP(address ?? '');
    if (!family) continue;
    for (const name of names) {
      const key = normalizeHost(name);
      const entries = hosts.get(key) ?? [];
      if (!entries.some((entry) => entry.address === address)) entries.push({ address, family });
      hosts.set(key, entries);
    }
  }
  return { servers, hosts };
}

function lookupError(hostname, causes) {
  const code = causes.some((error) => !NOT_FOUND.has(error?.code)) ? 'EAI_AGAIN' : 'ENOTFOUND';
  return Object.assign(new Error(`getaddrinfo ${code} ${hostname}`), {
    code, errno: code, syscall: 'getaddrinfo', hostname,
  });
}

export function createLookup({ resolvConf, hostsFile, Resolver = dns.Resolver, watch = true, cache = false } = {}) {
  let current;
  let configurationError;
  const answerCache = cache ? new Map() : null;
  let ifaceCache = null;
  const useTtlOption = cache && Resolver === dns.Resolver;
  const cachePut = (key, value) => {
    if (!answerCache) return;
    if (answerCache.size >= DNS_CACHE_MAX && !answerCache.has(key)) {
      answerCache.delete(answerCache.keys().next().value);
    }
    answerCache.set(key, value);
  };
  const refresh = () => {
    try {
      const config = readDnsConfig(fs.readFileSync(resolvConf, 'utf8'), fs.readFileSync(hostsFile, 'utf8'));
      const resolver = () => {
        const instance = new Resolver({ timeout: 2000, tries: 2 });
        instance.setServers(config.servers);
        return instance;
      };
      current = { ...config, resolvers: { 4: resolver(), 6: resolver() } };
      configurationError = undefined;
      answerCache?.clear();
      ifaceCache = null;
    } catch (error) {
      configurationError = error;
      answerCache?.clear();
      ifaceCache = null;
      if (!current) throw error;
    }
  };
  refresh();
  let watcher;
  if (watch) {
    watcher = fs.watch(dirname(resolvConf), { persistent: false }, (_event, filename) => {
      if (filename == null || ['resolv.conf', 'hosts'].includes(String(filename))) refresh();
    });
    watcher.on('error', (error) => { configurationError = error; });
  }

  function availableFamilies() {
    const now = Date.now();
    const elapsed = cache ? performance.now() : 0;
    if (cache && ifaceCache !== null && now < ifaceCache.expiresAt &&
        elapsed < ifaceCache.elapsedExpiresAt) return ifaceCache.available;
    let available = null;
    try {
      const entries = Object.values(networkInterfaces()).flat();
      if (entries.length) {
        available = new Set(entries.filter((e) => e && !e.internal)
          .map((e) => e.family === 'IPv6' || e.family === 6 ? 6 : 4));
      }
    } catch {  }
    if (cache) ifaceCache = {
      available, expiresAt: now + IFACE_CACHE_TTL_MS, elapsedExpiresAt: elapsed + IFACE_CACHE_TTL_MS,
    };
    return available;
  }

  async function resolve(hostname, options) {
    if (configurationError && configurationError.syscall !== 'watch') refresh();
    if (configurationError) throw lookupError(hostname, [{ code: 'ESERVFAIL' }]);
    const snapshot = current;
    const family = options.family === 'IPv4' ? 4 : options.family === 'IPv6' ? 6 : (options.family ?? 0);
    const hints = options.hints ?? 0;
    let families = family ? [family] : [4, 6];
    const mapped = family === 6 && Boolean(hints & dns.V4MAPPED);
    if (mapped) families.push(4);
    if (hints & dns.ADDRCONFIG) {
      const available = availableFamilies();
      if (available !== null) families = families.filter((value) => available.has(value));
    }
    const normalized = normalizeHost(hostname);
    const hostEntries = snapshot.hosts.get(normalized);
    const failures = [];
    let answers;
    if (hostEntries) answers = hostEntries.filter((entry) => families.includes(entry.family))
      .map(({ address, family }) => ({ address, family }));
    else {
      const asciiName = domainToASCII(hostname) || hostname;
      const query = (value, resolver) => new Promise((done) => {
        const method = value === 4 ? 'resolve4' : 'resolve6';
        const onReply = (error, records) => {
          if (error) return done({ error, answers: [], ttlMs: 0 });
          let minTtl = Infinity;
          const mappedAnswers = records.map((record) => {
            if (typeof record === 'string') return { address: record, family: value };
            if (typeof record.ttl === 'number' && Number.isFinite(record.ttl) && record.ttl < minTtl) {
              minTtl = record.ttl;
            }
            return { address: record.address, family: value };
          });
          const ttlMs = Number.isFinite(minTtl) && minTtl > 0
            ? Math.min(DNS_CACHE_MAX_TTL_MS, Math.max(DNS_CACHE_MIN_TTL_MS, minTtl * 1000))
            : 0;
          done({ error: null, answers: mappedAnswers, ttlMs });
        };
        if (useTtlOption) resolver[method](asciiName, { ttl: true }, onReply);
        else resolver[method](asciiName, onReply);
      });
      const cacheResponse = (cacheKey, response) => {
        if (answerCache && current === snapshot && !response.error && response.answers.length && response.ttlMs > 0) {
          cachePut(cacheKey, {
            answers: response.answers.map(({ address, family }) => ({ address, family })),
            expiresAt: Date.now() + response.ttlMs,
            elapsedExpiresAt: performance.now() + response.ttlMs,
          });
        }
      };
      const now = answerCache ? Date.now() : 0;
      const elapsed = answerCache ? performance.now() : 0;
      const responses = await Promise.all(families.map(async (value) => {
        const cacheKey = answerCache ? `${value}:${normalized}` : '';
        if (answerCache) {
          const hit = answerCache.get(cacheKey);
          if (hit !== undefined) {
            if (now < hit.expiresAt && elapsed < hit.elapsedExpiresAt) {
              return { error: null, answers: hit.answers.map(({ address, family }) => ({ address, family })), ttlMs: 0 };
            }
            answerCache.delete(cacheKey);
          }
        }
        const response = await query(value, snapshot.resolvers[value]);
        cacheResponse(cacheKey, response);
        return response;
      }));
      if (snapshot.servers.length > 1 && !responses.some((response) => response.answers.length)) {
        await Promise.all(families.map(async (value, index) => {
          if (responses[index].error?.code !== 'EREFUSED') return;
          for (const server of snapshot.servers) {
            const resolver = new Resolver({ timeout: 2000, tries: 2 });
            resolver.setServers([server]);
            const response = await query(value, resolver);
            responses[index] = response;
            cacheResponse(`${value}:${normalized}`, response);
            if (!response.error || NOT_FOUND.has(response.error.code)) break;
          }
        }));
      }
      for (const response of responses) if (response.error) failures.push(response.error);
      answers = responses.flatMap((response) => response.answers);
    }
    if (mapped) {
      const ipv6 = answers.filter((entry) => entry.family === 6);
      const ipv4 = answers.filter((entry) => entry.family === 4);
      answers = [...ipv6, ...(!ipv6.length || (hints & dns.ALL) ? ipv4.map((entry) => ({
        address: `::ffff:${entry.address}`, family: 6,
      })) : [])];
    }
    const order = options.order ?? (options.verbatim === undefined ? dns.getDefaultResultOrder()
      : options.verbatim ? 'verbatim' : 'ipv4first');
    if (order !== 'verbatim') answers.sort((a, b) => order === 'ipv6first' ? b.family - a.family : a.family - b.family);
    if (!answers.length) throw lookupError(hostname, failures);
    return answers;
  }

  function lookup(hostname, options, callback) {
    if (typeof options === 'function') { callback = options; options = undefined; }
    let parsed = typeof callback === 'function' ? fastValidateOptions(options, false) : null;
    if (parsed === null) {
      nativeLookup('127.0.0.1', options, typeof callback === 'function' ? () => {} : callback);
      parsed = typeof options === 'number' ? { family: options } : (options ?? {});
    }
    if (!hostname || typeof hostname !== 'string' || hostname.includes('\0') || isIP(hostname)) {
      return nativeLookup(hostname, options, callback);
    }
    resolve(hostname, parsed).then(
      (answers) => parsed.all ? process.nextTick(callback, null, answers)
        : process.nextTick(callback, null, answers[0].address, answers[0].family),
      (error) => process.nextTick(callback, error),
    );
    return {};
  }
  function callbackPromise(hostname, options) {
    return new Promise((fulfill, reject) => lookup(hostname, options, (error, address, family) => {
      if (error) reject(error);
      else fulfill(Array.isArray(address) ? address : { address, family });
    }));
  }
  async function promiseLookup(hostname, options) {
    const parsed = fastValidateOptions(options, true);
    if (parsed === null) {
      await nativePromiseLookup('127.0.0.1', options);
      return callbackPromise(hostname, options);
    }
    if (!hostname || typeof hostname !== 'string' || hostname.includes('\0') || isIP(hostname)) {
      return nativePromiseLookup(hostname, options);
    }
    const answers = await resolve(hostname, parsed);
    return parsed.all ? answers : answers[0];
  }
  lookup[promisify.custom] = callbackPromise;
  return { lookup, promiseLookup, refresh, close: () => watcher?.close() };
}

export function installLookup(options) {
  const adapter = createLookup({ cache: true, ...options });
  dns.lookup = adapter.lookup;
  dns.promises.lookup = adapter.promiseLookup;
  syncBuiltinESMExports();
  return adapter;
}
