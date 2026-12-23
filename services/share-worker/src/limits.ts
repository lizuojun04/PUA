import type { Env } from './env';

export interface RateLimiter {
  limit(options: { key: string }): Promise<{ success: boolean }>;
}

export function clientKey(request: Request): string {
  const ip = request.headers.get('CF-Connecting-IP')?.trim() || 'unknown';
  if (!ip.includes(':')) return ip;
  return expandV6(ip).slice(0, 4).join(':') + '::/64';
}

function expandV6(ip: string): string[] {
  const clean = ip.split('%')[0]!.toLowerCase();
  const [head, tail] = clean.includes('::') ? clean.split('::', 2) : [clean, null];
  const left = head ? head.split(':') : [];
  const right = tail ? tail.split(':') : [];
  const entryCount = clean.includes('.') ? 7 : 8;
  const fill = tail === null ? [] : new Array(Math.max(0, entryCount - left.length - right.length)).fill('0');
  return [...left, ...fill, ...right].map((g) => g.replace(/^0+(?=.)/, '') || '0');
}

export async function burstAllowed(limiter: RateLimiter | undefined, key: string): Promise<boolean> {
  if (!limiter) return true;
  try {
    return (await limiter.limit({ key })).success;
  } catch (e) {
    console.error('rate limit binding failed', e instanceof Error ? e.message : String(e));
    return true;
  }
}

export async function hashKey(key: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode('dshgo-share:' + key));
  return [...new Uint8Array(digest).slice(0, 12)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export interface HourlyQuota {
  allowed: boolean;
  retryAfter: number;
  commit(): Promise<void>;
}

export async function uploadQuota(env: Env, key: string, now = Date.now()): Promise<HourlyQuota> {
  const configured = Number(env.UPLOADS_PER_HOUR?.trim() || '20');
  const perHour = Number.isNaN(configured) ? 20 : configured;
  const hour = Math.floor(now / 3_600_000);
  const retryAfter = Math.max(1, Math.ceil(((hour + 1) * 3_600_000 - now) / 1000));
  if (perHour === 0) return { allowed: false, retryAfter, commit: async () => {} };
  const kv = env.QUOTA;
  if (!kv) return { allowed: true, retryAfter, commit: async () => {} };
  const kvKey = `up:${hour}:${await hashKey(key)}`;
  let count = 0;
  try {
    count = Number(await kv.get(kvKey)) || 0;
  } catch {
    count = 0;
  }
  return {
    allowed: count < perHour,
    retryAfter,
    commit: async () => {
      try {
        await kv.put(kvKey, String(count + 1), { expirationTtl: 2 * 3600 });
      } catch {
      }
    },
  };
}
