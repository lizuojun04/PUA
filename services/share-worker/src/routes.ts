import type { Env } from './env';

export type RouteId = 'cn' | 'global' | 'github';

export const ROUTE_IDS: readonly RouteId[] = ['cn', 'global', 'github'];

export interface Route {
  id: RouteId;
  url: string;
}

export const GITHUB_REPO = 'lizuojun04/PUA';

function baseUrl(value: string | undefined): string | null {
  const raw = value?.trim();
  if (!raw) return null;
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return null;
  }
  if (url.protocol !== 'https:' && !(url.protocol === 'http:' && (url.hostname === '127.0.0.1' || url.hostname === 'localhost'))) return null;
  if (url.search || url.hash || url.username || url.password) return null;
  return url.toString().replace(/\/*$/, '/');
}

export function cnBase(env: Env): string | null {
  return baseUrl(env.CN_BASE_URL);
}

export function parseRoutes(value: unknown): RouteId[] {
  const listed = Array.isArray(value) ? value : [];
  return ROUTE_IDS.filter((id) => id === 'global' || listed.includes(id));
}

const path = (version: string, name: string) => `${encodeURIComponent(version)}/${encodeURIComponent(name)}`;

export function githubUrl(version: string, name: string): string {
  return `https://github.com/${GITHUB_REPO}/releases/download/v${path(version, name)}`;
}

export function dlUrl(env: Env, build: { version: string; name: string; onDl: boolean }): string | null {
  const base = build.onDl ? baseUrl(env.DL_BASE_URL) : null;
  return base && `${base}download/${path(build.version, build.name)}`;
}

export function routesFor(env: Env, build: { version: string; name: string; routeIds: readonly RouteId[] }, global: string): Route[] {
  const routes: Route[] = [];
  for (const id of ROUTE_IDS) {
    if (id === 'global') routes.push({ id, url: global });
    else if (!build.routeIds.includes(id)) continue;
    else if (id === 'cn') {
      const base = cnBase(env);
      if (base) routes.push({ id, url: base + path(build.version, build.name) });
    } else routes.push({ id, url: githubUrl(build.version, build.name) });
  }
  return routes;
}

export function countryOf(request: Request): string | null {
  const country = (request as { cf?: { country?: unknown } }).cf?.country;
  return typeof country === 'string' && /^[A-Za-z]{2}$/.test(country) ? country.toUpperCase() : null;
}

export function pickRoute(routes: readonly Route[], country: string | null, requested?: string | null): RouteId {
  const has = (id: string | null | undefined): id is RouteId => !!id && routes.some((r) => r.id === id);
  if (has(requested)) return requested;
  if (country === 'CN' && has('cn')) return 'cn';
  return 'global';
}
