import type { Env } from './env';
import { VIEWER_HEADERS } from './generated/pages';

const COMMON: Record<string, string> = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
  'X-Robots-Tag': 'noindex',
  'Strict-Transport-Security': 'max-age=31536000',
};

export function redirect(location: string, status = 302): Response {
  return new Response(null, { status, headers: { ...COMMON, Location: location, 'Cache-Control': 'no-store' } });
}

export function notFound(): Response {
  return new Response('Not found', {
    status: 404,
    headers: { ...COMMON, 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' },
  });
}

export async function viewer(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  url.pathname = '/c.html';
  url.search = '';
  const res = await env.ASSETS.fetch(new Request(url.toString(), { method: request.method, headers: request.headers }));
  if (res.status === 404) return notFound();
  const headers = new Headers(res.headers);
  for (const [k, v] of Object.entries(VIEWER_HEADERS)) headers.set(k, v);
  return new Response(res.body, { status: res.status, statusText: res.statusText, headers });
}
