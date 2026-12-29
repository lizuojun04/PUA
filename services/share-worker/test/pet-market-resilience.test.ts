import { readFileSync } from 'node:fs';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { petMarket, publishPetCatalog, publishPetMarket } from '../src/pet-market';
import { publicationKey, releaseBinding } from '../src/pet-market-state';
import { stageKey, STAGE_ASSETS } from '../src/pet-market-stage';
import { makeCtx, makeEnv } from './fakes';
import { FixedStream, PetBucket, sha } from './pet-market-fakes';

const fixture = JSON.parse(readFileSync(new URL('./fixtures/pet-market-builder.json', import.meta.url), 'utf8'));
const encode = (v: unknown) => new TextEncoder().encode(JSON.stringify(v));
const request = (path: string, method = 'GET', headers: Record<string, string> = {}) =>
  new Request('https://go.example' + path, { method, headers });
function setup(count = 1) {
  const dl = new PetBucket(), docs = structuredClone(fixture);
  const files = new Map<string, Uint8Array>(Object.entries(docs.files).map(([path, value]) => [path, new Uint8Array(Buffer.from(value as string, 'base64'))]));
  docs.pets.pets = Array.from({ length: count }, (_, index) => {
    const row = structuredClone(fixture.pets.pets[0]);
    row.id = 'test-' + index;
    for (const asset of [row, row.preview.png, row.preview.gif]) {
      const source = files.get(asset.url)!;
      asset.url = `/market/pets/${row.id}/${row.version}/${asset.url.split('/').at(-1)}`;
      files.set(asset.url, source);
    }
    return row;
  });
  const { env } = makeEnv({ DL: dl as unknown as R2Bucket, MARKET_SOURCE_URL: 'https://source.example/catalog/' });
  const feed = vi.spyOn(globalThis, 'fetch').mockImplementation(async input => {
    const path = String(input).slice(env.MARKET_SOURCE_URL!.length);
    if (path === 'pets.json') return Response.json(docs.pets);
    const body = files.get('/market/' + path);
    return body ? new Response(body.slice()) : new Response(null, { status: 404 });
  });
  return { dl, docs, files, env, feed, ...makeCtx() };
}
const stagePets = async (c: ReturnType<typeof setup>) => {
  for (const row of c.docs.pets.pets) {
    for (const file of [row, row.preview.png, row.preview.gif]) await c.dl.put(file.url.slice(1), c.files.get(file.url)!);
  }
};
const savedStage = (c: ReturnType<typeof setup>) => JSON.parse(new TextDecoder().decode(c.dl.objects.get(stageKey('pets'))!.bytes));
beforeEach(() => {
  vi.stubGlobal('FixedLengthStream', FixedStream);
  vi.spyOn(Date, 'now').mockReturnValue(Date.parse('2026-11-08T01:00:00.000Z'));
});
afterEach(() => { vi.restoreAllMocks(); vi.unstubAllGlobals(); });

it.each([200, 333])('finishes a %s-pet directory across cold runs below the 1000 internal operation limit', async count => {
  const c = setup(count), counts = new Map<string, number>();
  await stagePets(c);
  let operations = 0;
  const counted = new Proxy(c.dl, { get(target, property) {
    const value = Reflect.get(target, property);
    if (!['get', 'put', 'head', 'delete'].includes(String(property))) return value;
    return async (...args: any[]) => {
      operations++;
      if (operations > 1000) throw new Error('synthetic R2 internal-operation ceiling');
      if (property === 'head' && String(args[0]).startsWith('market/pets/'))
        counts.set(args[0], (counts.get(args[0]) ?? 0) + 1);
      return value.apply(target, args);
    };
  } });
  const perRun: number[] = [];
  for (let i = 0; i < 12 && !c.dl.objects.has(publicationKey('pets')); i++) {
    operations = 0;
    vi.resetModules();
    const restarted = await import('../src/pet-market');
    const env = { ...c.env, DL: counted as unknown as R2Bucket };
    try { await restarted.publishPetCatalog(env, 'pets'); }
    catch (error) { expect((error as { code?: string }).code).toBe('stage-budget'); }
    perRun.push(operations);
    expect(operations).toBeLessThan(900);
  }
  expect(c.dl.objects.has(publicationKey('pets'))).toBe(true);
  expect(perRun.length).toBeGreaterThan(1);
  expect(counts.size).toBe(3 * count);
  expect(Math.max(...counts.values())).toBe(1);
  expect(c.feed.mock.calls.every(([url]) => String(url).endsWith('/pets.json'))).toBe(true);
});

it.each(['candidate', 'source', 'profile', 'base', 'total'])('starts a new sweep when the checkpoint %s identity changes', async change => {
  const c = setup(STAGE_ASSETS / 3 + 1);
  await stagePets(c);
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stage-budget');
  const first = c.docs.pets.pets[0].url.slice(1);
  const checks = vi.spyOn(c.dl, 'head');
  const checkpoint = savedStage(c);
  expect(checkpoint.cursor).toBe(STAGE_ASSETS);
  if (change === 'candidate') c.docs.pets.generatedAt = '2026-11-08T00:02:00.000Z';
  if (change === 'source') c.env.MARKET_SOURCE_URL = 'https://different-source.example/catalog/';
  if (change === 'profile' || change === 'total') {
    if (change === 'profile') checkpoint.profile = '0'.repeat(64);
    else checkpoint.total--;
    await c.dl.put(stageKey('pets'), encode(checkpoint));
  }
  if (change === 'base') {
    const old = { ...c.docs.pets, generatedAt: '2026-11-07T00:00:00.000Z', pets: [] };
    await c.dl.put(publicationKey('pets'), encode({ publication: 1, kind: 'pets', catalogText: JSON.stringify(old), releases: [] }));
  }
  const previous = c.dl.objects.get(publicationKey('pets'))?.bytes.slice();
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stage-budget');
  expect(checks).toHaveBeenCalledWith(first);
  expect(savedStage(c).cursor).toBe(STAGE_ASSETS);
  expect(c.dl.objects.get(publicationKey('pets'))?.bytes).toEqual(previous);
});

it('allows only one of two concurrent final-batch checkpoint CAS writers to publish', async () => {
  const c = setup(STAGE_ASSETS / 3 + 1);
  await stagePets(c);
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stage-budget');
  const get = c.dl.get.bind(c.dl), ready = Promise.withResolvers<void>();
  let reads = 0;
  vi.spyOn(c.dl, 'get').mockImplementation(async (key, options) => {
    const object = await get(key, options);
    if (key === stageKey('pets')) {
      if (++reads === 2) ready.resolve();
      await ready.promise;
    }
    return object;
  });
  const results = await Promise.allSettled([
    publishPetCatalog({ ...c.env }, 'pets'), publishPetCatalog({ ...c.env }, 'pets'),
  ]);
  expect(results.filter(r => r.status === 'fulfilled')).toHaveLength(1);
  expect(results.filter(r => r.status === 'rejected').map(r => r.reason.code)).toEqual(['stage-conflict']);
  expect(c.dl.writes.filter(key => key === publicationKey('pets'))).toHaveLength(1);
});

it.each(['read', 'write', 'invalid', 'oversized'])('does not publish with a %s checkpoint failure', async fault => {
  const c = setup(STAGE_ASSETS / 3 + 1);
  await stagePets(c);
  const key = stageKey('pets');
  if (fault === 'read') {
    const get = c.dl.get.bind(c.dl);
    vi.spyOn(c.dl, 'get').mockImplementation(async (path, options) => {
      if (path === key) throw new Error('checkpoint read unavailable');
      return get(path, options);
    });
  } else if (fault === 'write') {
    const put = c.dl.put.bind(c.dl);
    vi.spyOn(c.dl, 'put').mockImplementation(async (path, value, options) => {
      if (path === key) throw new Error('checkpoint write unavailable');
      return put(path, value, options);
    });
  } else await c.dl.put(key, fault === 'invalid' ? '{"stage":1,"cursor":999999}' : ' '.repeat(4097));
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow();
  expect(c.dl.objects.has(publicationKey('pets'))).toBe(false);
});

it('does not advance a checkpoint or publication past a failed asset verification', async () => {
  const c = setup(STAGE_ASSETS / 3 + 1);
  await stagePets(c);
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stage-budget');
  const before = c.dl.objects.get(stageKey('pets'))!.bytes.slice();
  const last = c.docs.pets.pets.at(-1);
  await c.dl.put(last.url.slice(1), new Uint8Array(last.size));
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stored-integrity');
  expect(c.dl.objects.get(stageKey('pets'))!.bytes).toEqual(before);
  expect(c.dl.objects.has(publicationKey('pets'))).toBe(false);
  await c.dl.put(last.url.slice(1), c.files.get(last.url)!);
  await publishPetCatalog(c.env, 'pets');
  expect(c.dl.objects.has(publicationKey('pets'))).toBe(true);
});

it('resets a completed unchanged sweep and repairs a later missing first asset', async () => {
  const c = setup(STAGE_ASSETS / 3 + 1);
  await stagePets(c);
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stage-budget');
  await publishPetCatalog(c.env, 'pets');
  const published = c.dl.objects.get(publicationKey('pets'))!.bytes.slice();
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stage-budget');
  await publishPetCatalog(c.env, 'pets');
  expect(savedStage(c).cursor).toBe(0);
  const row = c.docs.pets.pets[0];
  c.dl.objects.delete(row.url.slice(1));
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stage-budget');
  expect(c.dl.objects.get(row.url.slice(1))!.bytes).toEqual(c.files.get(row.url));
  expect(c.dl.objects.get(publicationKey('pets'))!.bytes).toEqual(published);
});

it('fails closed on deletion after an earlier verified batch and repairs it in the next sweep', async () => {
  const c = setup(STAGE_ASSETS / 3 + 1);
  await stagePets(c);
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stage-budget');
  const row = c.docs.pets.pets[0];
  c.dl.objects.delete(row.url.slice(1));
  await publishPetCatalog(c.env, 'pets');
  expect((await petMarket(request(row.url), c.env, c.ctx)).status).toBe(503);
  await expect(publishPetCatalog(c.env, 'pets')).rejects.toThrow('stage-budget');
  expect((await petMarket(request(row.url), c.env, c.ctx)).status).toBe(200);
});

it.each(['identical', 'metadata-only'])('repairs missing pet ZIP and previews for a %s catalogue', async mode => {
  const c = setup(); await publishPetCatalog(c.env, 'pets');
  const row = c.docs.pets.pets[0], keys = [row.url, row.preview.png.url, row.preview.gif.url];
  for (const path of keys) c.dl.objects.delete(path.slice(1));
  if (mode === 'metadata-only') { c.docs.pets.generatedAt = '2026-11-08T00:02:00.000Z'; row.minApp = '1.0.14'; }
  await publishPetCatalog(c.env, 'pets');
  for (const path of keys) expect(c.dl.objects.has(path.slice(1)), path).toBe(true);
});

it('uses current conditional metadata to avoid repeatedly transferring a validated publication body', async () => {
  const c = setup(); await publishPetCatalog(c.env, 'pets');
  const get = c.dl.get.bind(c.dl), key = publicationKey('pets');
  let bodies = 0, checks = 0;
  vi.spyOn(c.dl, 'get').mockImplementation(async (path, options) => {
    const value = await get(path, options);
    if (path === key) { checks++; if (value && 'body' in value) bodies++; }
    return value;
  });
  const row = c.docs.pets.pets[0];
  await petMarket(request('/market/pets.json'), c.env, c.ctx);
  const first = bodies;
  for (const req of [request(row.url, 'HEAD'), request(row.url, 'GET', { Range: 'bytes=0-3' }),
    request('/market/pets.json', 'GET', { 'If-None-Match': '*' })])
    expect((await petMarket(req, c.env, c.ctx)).status).toBeLessThan(400);
  expect(checks).toBe(4);
  expect(bodies).toBe(first);
});

it('rejects with only sanitized failure codes', async () => {
  const c = setup();
  const log = vi.spyOn(console, 'error').mockImplementation(() => {});
  c.feed.mockRejectedValue(new Error('secret upstream payload token=DO_NOT_EXPOSE'));
  await expect(publishPetMarket(c.env)).rejects.toThrow(/pet-market-publish-failed/);
  expect(c.feed.mock.calls.map(([url]) => String(url).split('/').at(-1))).toEqual(['pets.json']);
  expect(JSON.stringify(log.mock.calls)).not.toContain('DO_NOT_EXPOSE');
});

it('reports a durably deferred batch, then succeeds on completion', async () => {
  const c = setup(STAGE_ASSETS / 3 + 1);
  await stagePets(c);
  vi.spyOn(console, 'error').mockImplementation(() => {});
  await expect(publishPetMarket(c.env)).rejects.toThrow('pet-market-publish-failed:pets=stage-budget');
  expect(c.dl.objects.has(publicationKey('pets'))).toBe(false);
  expect(savedStage(c).cursor).toBe(STAGE_ASSETS);
  await expect(publishPetMarket(c.env)).resolves.toBeUndefined();
  expect(c.dl.objects.has(publicationKey('pets'))).toBe(true);
});

it('single-flights a large cold envelope while every concurrent request checks its current ETag', async () => {
  const c = setup(); await publishPetCatalog(c.env, 'pets');
  const row = c.docs.pets.pets[0], key = publicationKey('pets');
  const state = JSON.parse(new TextDecoder().decode(c.dl.objects.get(key)!.bytes));
  const binding = JSON.stringify(releaseBinding(row));
  state.releases = Array.from({ length: 6000 }, (_, i) =>
    JSON.parse(i ? binding.replaceAll(row.version, `2.0.${i}`) : binding));
  const bytes = encode(state);
  expect(bytes.length).toBeGreaterThan(3 * 1024 * 1024);
  await c.dl.put(key, bytes);
  const get = c.dl.get.bind(c.dl), cold = { ...c.env };
  let bodies = 0, checks = 0;
  vi.spyOn(c.dl, 'get').mockImplementation(async (path, options) => {
    const value = await get(path, options);
    if (path === key) { checks++; if (value && 'body' in value) bodies++; }
    return value;
  });
  const responses = await Promise.all(Array.from({ length: 16 }, (_, i) => petMarket(i % 3 === 0
    ? request('/market/pets.json', 'HEAD') : i % 3 === 1 ? request(row.url, 'HEAD')
      : request(row.url, 'GET', { Range: 'bytes=0-3' }), cold, c.ctx)));
  expect(responses.every(response => response.status === 200 || response.status === 206)).toBe(true);
  expect(checks).toBe(16);
  expect(bodies).toBe(1);
});

it('a waiter performs a fresh conditional read and observes a withdrawal committed during the first body read', async () => {
  const c = setup(); await publishPetCatalog(c.env, 'pets');
  const key = publicationKey('pets'), row = c.docs.pets.pets[0];
  const original = c.dl.objects.get(key)!.bytes.slice(), get = c.dl.get.bind(c.dl);
  const entered = Promise.withResolvers<void>(), release = Promise.withResolvers<void>();
  let first = true;
  vi.spyOn(c.dl, 'get').mockImplementation(async (path, options) => {
    const object = await get(path, options);
    if (path !== key || !first || !object || !('body' in object)) return object;
    first = false;
    void object.body.cancel();
    entered.resolve();
    return { ...object, body: new ReadableStream({ async start(controller) {
      await release.promise; controller.enqueue(original); controller.close();
    } }) };
  });
  const cold = { ...c.env };
  const reader = petMarket(request('/market/pets.json'), cold, c.ctx);
  await entered.promise;
  const waiter = petMarket(request(row.url), cold, c.ctx);
  const state = JSON.parse(new TextDecoder().decode(original));
  state.catalogText = JSON.stringify({ ...c.docs.pets, generatedAt: '2026-11-08T00:02:00.000Z', pets: [],
    withdrawn: [{ id: row.id, version: row.version, reason: 'Synthetic withdrawal' }] });
  await c.dl.put(key, encode(state));
  release.resolve();
  expect((await reader).status).toBe(200);
  expect((await waiter).status).toBe(410);
});

it.each(['missing', 'error', 'invalid', 'metadata-etag', 'metadata-size'])('never authorizes from cached history after current publication %s', async fault => {
  const c = setup(); await publishPetCatalog(c.env, 'pets');
  const key = publicationKey('pets'), row = c.docs.pets.pets[0];
  await petMarket(request('/market/pets.json'), c.env, c.ctx);
  const original = c.dl.objects.get(key)!.bytes.slice(), get = c.dl.get.bind(c.dl);
  if (fault === 'missing') c.dl.objects.delete(key);
  else if (fault === 'invalid') await c.dl.put(key, encode({ publication: 1, kind: 'pets', catalogText: JSON.stringify(c.docs.pets), releases: [] }));
  const bad = vi.spyOn(c.dl, 'get').mockImplementation(async (path, options) => {
    if (path !== key) return get(path, options);
    if (fault === 'error') throw new Error('synthetic current publication read outage');
    const object = await get(path, options);
    return !object || !fault.startsWith('metadata-') ? object : { ...object,
      ...(fault === 'metadata-etag' ? { httpEtag: '"unexpected-current-etag"' } : { size: object.size + 1 }) };
  });
  expect((await petMarket(request(row.url, 'HEAD'), c.env, c.ctx)).status).toBe(fault === 'missing' ? 404 : 503);
  bad.mockRestore();
  await c.dl.put(key, original);
  let reloaded = false;
  vi.spyOn(c.dl, 'get').mockImplementation(async (path, options) => {
    const object = await get(path, options);
    if (path === key) { expect(options?.onlyIf).toBeUndefined(); reloaded = !!object && 'body' in object; }
    return object;
  });
  expect((await petMarket(request(row.url, 'HEAD'), c.env, c.ctx)).status).toBe(200);
  expect(reloaded).toBe(true);
});
