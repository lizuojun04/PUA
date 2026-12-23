export const ALPHABET = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
export const ID_LENGTH = 10;

export type Ttl = '7d' | '30d' | 'forever';

interface Tier {
  ttl: Ttl;
  prefix: string;
  days: number | null;
  from: number;
  to: number;
}

export const TIERS: readonly Tier[] = [
  { ttl: '7d', prefix: '7d/', days: 7, from: 0, to: 20 },
  { ttl: '30d', prefix: '30d/', days: 30, from: 20, to: 40 },
  { ttl: 'forever', prefix: 'keep/', days: null, from: 40, to: 62 },
];

export const DEFAULT_TTL: Ttl = '30d';

const ID_PATTERN = new RegExp(`^[0-9A-Za-z]{${ID_LENGTH}}$`);

export function parseTtl(value: string | null): Ttl | null {
  if (value === null || value === '') return DEFAULT_TTL;
  return TIERS.some((t) => t.ttl === value) ? (value as Ttl) : null;
}

export function tierOfTtl(ttl: Ttl): Tier {
  return TIERS.find((t) => t.ttl === ttl)!;
}

export function tierOfId(id: string): Tier | null {
  if (!ID_PATTERN.test(id)) return null;
  const at = ALPHABET.indexOf(id[0]!);
  return TIERS.find((t) => at >= t.from && at < t.to) ?? null;
}

export function objectKey(id: string): string | null {
  const tier = tierOfId(id);
  return tier ? tier.prefix + id : null;
}

export function newId(ttl: Ttl): string {
  const tier = tierOfTtl(ttl);
  const buf = new Uint8Array(16);
  let at = buf.length;
  function randomBelow(n: number): number {
    const limit = 256 - (256 % n);
    for (;;) {
      if (at === buf.length) {
        crypto.getRandomValues(buf);
        at = 0;
      }
      const b = buf[at++]!;
      if (b < limit) return b % n;
    }
  }
  let id = ALPHABET[tier.from + randomBelow(tier.to - tier.from)]!;
  while (id.length < ID_LENGTH) id += ALPHABET[randomBelow(ALPHABET.length)]!;
  return id;
}

export function expiresAt(tier: Tier, uploaded: Date): Date | null {
  return tier.days === null ? null : new Date(uploaded.getTime() + tier.days * 86_400_000);
}
