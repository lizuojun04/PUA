import { failureCategory } from './api';
import type { Env } from './env';
import { clientKey } from './limits';
import { countryOf } from './routes';

const DAY_MS = 86_400_000;
const OFFSET_MS = 8 * 3_600_000;

export function statsDay(now = Date.now()): string {
  return new Date(now + OFFSET_MS).toISOString().slice(0, 10);
}

export function nextDayStart(now = Date.now()): number {
  return Math.floor((now + OFFSET_MS) / DAY_MS) * DAY_MS + DAY_MS - OFFSET_MS;
}

export function addDays(day: string, days: number): string {
  return new Date(Date.parse(`${day}T00:00:00Z`) + days * DAY_MS).toISOString().slice(0, 10);
}

const encoder = new TextEncoder();

function base64url(bytes: Uint8Array): string {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function hex(bytes: ArrayBuffer, take: number): string {
  return [...new Uint8Array(bytes).slice(0, take)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

let hmacMemo: { secret: string; key: CryptoKey } | null = null;

export async function hmacHex(key: string | CryptoKey, message: string, bytes: number): Promise<string> {
  let k: CryptoKey;
  if (typeof key !== 'string') {
    k = key;
  } else if (hmacMemo?.secret === key) {
    k = hmacMemo.key;
  } else {
    k = await crypto.subtle.importKey('raw', encoder.encode(key), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
    hmacMemo = { secret: key, key: k };
  }
  return hex(await crypto.subtle.sign('HMAC', k, encoder.encode(message)), bytes);
}


interface Salt {
  day: string;
  salt: string;
}

type StoredSalt = Salt | { minDay: string };

function saltDay(stored: StoredSalt): string {
  return 'minDay' in stored ? stored.minDay : stored.day;
}

export class StatsSalt {
  now = () => Date.now();

  constructor(private readonly state: DurableObjectState) {}

  async fetch(): Promise<Response> {
    const now = this.now();
    const day = statsDay(now);
    let stored = await this.state.storage.get<StoredSalt>('salt');
    const floor = stored && saltDay(stored);
    const active = stored && 'salt' in stored;
    if (!floor || floor < day || (floor === day && !active)) {
      stored = { day, salt: base64url(crypto.getRandomValues(new Uint8Array(32))) };
      await this.state.storage.put('salt', stored);
      await this.state.storage.setAlarm(nextDayStart(now));
    }
    return new Response(JSON.stringify(stored), { headers: { 'Content-Type': 'application/json' } });
  }

  async alarm(): Promise<void> {
    const stored = await this.state.storage.get<StoredSalt>('salt');
    if (!stored) return;
    const day = statsDay(this.now());
    if (saltDay(stored) >= day) {
      if ('salt' in stored) await this.state.storage.setAlarm(Date.parse(stored.day) + DAY_MS - OFFSET_MS);
      return;
    }
    await this.state.storage.put('salt', { minDay: day });
  }
}

let saltMemo: { day: string; key: CryptoKey } | null = null;
let saltPending: { day: string; result: Promise<CryptoKey | null> } | null = null;

export function resetStatsMemo(): void {
  hmacMemo = null;
  saltMemo = null;
  saltPending = null;
}

async function todaysKey(env: Env, now: number): Promise<CryptoKey | null> {
  const day = statsDay(now);
  if (saltMemo?.day === day) return saltMemo.key;
  if (!env.STATS_SALT) return null;
  if (saltPending?.day === day) return saltPending.result;
  const pending = { day, result: readDailyKey(env.STATS_SALT, day) };
  saltPending = pending;
  try {
    const key = await pending.result;
    if (key && saltPending === pending) saltMemo = { day, key };
    return key;
  } finally {
    if (saltPending === pending) saltPending = null;
  }
}

async function readDailyKey(namespace: DurableObjectNamespace, day: string): Promise<CryptoKey | null> {
  let stage = 'fetch';
  try {
    const stub = namespace.get(namespace.idFromName('salt'));
    const res = await stub.fetch('https://stats-salt/');
    stage = 'decode';
    const got = (await res.json()) as Salt;
    if (got.day !== day || typeof got.salt !== 'string' || got.salt.length < 32) return null;
    stage = 'import';
    return await crypto.subtle.importKey('raw', encoder.encode(got.salt), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  } catch (cause) {
    console.error('stats salt read failed', { stage, category: failureCategory(cause) });
    return null;
  }
}

export async function deviceCode(env: Env, request: Request, now = Date.now()): Promise<string> {
  const key = await todaysKey(env, now);
  if (!key) return '';
  return hmacHex(key, `${clientKey(request)}\n${request.headers.get('User-Agent') ?? ''}`, 8);
}


function write(dataset: AnalyticsEngineDataset | undefined, point: AnalyticsEngineDataPoint): void {
  if (!dataset) return;
  try {
    dataset.writeDataPoint(point);
  } catch (e) {
    console.error('stats write failed', e instanceof Error ? e.message : String(e));
  }
}

export async function countDownload(env: Env, request: Request, route: string, version: string, now = Date.now()): Promise<void> {
  if (!env.DOWNLOADS) return;
  const device = await deviceCode(env, request, now);
  write(env.DOWNLOADS, { indexes: [route], blobs: [statsDay(now), route, version, countryOf(request) ?? 'XX', device], doubles: [1] });
}

const ABIS = new Set(['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86']);

export function parseUpdaterAgent(ua: string | null): { app: string; abi: string } {
  const m = /^dsh-app-updater\/([0-9][0-9A-Za-z.+-]{0,39})(?:\s+\(([a-z0-9_-]{1,16})\))?/.exec(ua ?? '');
  return { app: m?.[1] ?? '', abi: m?.[2] && ABIS.has(m[2]) ? m[2] : '' };
}

export async function countCheck(env: Env, request: Request, now = Date.now()): Promise<void> {
  if (!env.CHECKS) return;
  const device = await deviceCode(env, request, now);
  const { app, abi } = parseUpdaterAgent(request.headers.get('User-Agent'));
  write(env.CHECKS, { indexes: [device || 'none'], blobs: [statsDay(now), device, app, abi, countryOf(request) ?? 'XX'], doubles: [1] });
}

export { write as writeStat };
