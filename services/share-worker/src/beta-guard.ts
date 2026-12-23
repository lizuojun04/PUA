import type { Env } from './env';

export const FAIL_LIMIT = 5;
export const BLOCK_SECONDS = 10 * 60;

interface Counter {
  count: number;
  resetAt: number;
  blockedUntil: number;
}

export interface GuardAnswer {
  count: number;
  blocked: boolean;
}

export class BetaGuard {
  constructor(
    private readonly state: DurableObjectState,
    _env?: unknown,
  ) {}

  now = () => Date.now();

  async fetch(request: Request): Promise<Response> {
    const action = new URL(request.url).pathname;
    if (request.method !== 'POST' || (action !== '/check' && action !== '/fail')) return new Response(null, { status: 404 });
    const now = this.now();
    let c = (await this.state.storage.get<Counter>('c')) ?? { count: 0, resetAt: 0, blockedUntil: 0 };
    if (c.resetAt <= now && c.blockedUntil <= now) c = { count: 0, resetAt: 0, blockedUntil: 0 };
    if (action === '/fail' && c.blockedUntil <= now) {
      c.count += 1;
      c.resetAt = now + BLOCK_SECONDS * 1000;
      if (c.count > FAIL_LIMIT) c.blockedUntil = now + BLOCK_SECONDS * 1000;
      await this.state.storage.put('c', c);
      await this.state.storage.setAlarm(Math.max(c.resetAt, c.blockedUntil));
    }
    const answer: GuardAnswer = { count: c.count, blocked: c.blockedUntil > now };
    return Response.json(answer);
  }

  async alarm(): Promise<void> {
    const c = await this.state.storage.get<Counter>('c');
    const now = this.now();
    if (c && Math.max(c.resetAt, c.blockedUntil) > now) {
      await this.state.storage.setAlarm(Math.max(c.resetAt, c.blockedUntil));
      return;
    }
    await this.state.storage.deleteAll();
  }
}

async function clientName(ip: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`beta-guard\n${ip}`));
  return [...new Uint8Array(digest).slice(0, 16)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export async function guard(env: Env, ip: string, action: 'check' | 'fail'): Promise<GuardAnswer | null> {
  const ns = env.BETA_GUARD;
  if (!ns) return null;
  try {
    const stub = ns.get(ns.idFromName(await clientName(ip)));
    const res = await stub.fetch(`https://guard/${action}`, { method: 'POST' });
    if (!res.ok) return null;
    return (await res.json()) as GuardAnswer;
  } catch (e) {
    console.error('beta guard failed', e instanceof Error ? e.message : String(e));
    return null;
  }
}
