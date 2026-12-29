import type { MarketAsset } from './pet-market-io';

export const INDEX_CAP = 2 * 1024 * 1024;
export const ZIP_CAP = 50 * 1024 * 1024;
export const PREVIEW_CAP = 4 * 1024 * 1024;
export type CatalogKind = 'pets';
export interface Withdrawal { id: string; version: string; reason: string }
interface Author { author: string; license: string; source: string; version: string; minApp: string }
export interface PetEntry extends MarketAsset, Author {
  id: string; title: { zh: string; en: string }; pixelArt: boolean;
  preview: { png: MarketAsset; gif: MarketAsset };
  risk: { level: 'low' | 'medium' | 'high'; flags: string[] };
  blockedVersions: string[];
}
export interface PetCatalog { schema: 1; generatedAt: string; pets: PetEntry[]; withdrawn: Withdrawal[] }
export type Catalog = PetCatalog;
const HASH = /^[a-f0-9]{64}$/;
const ID = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const NUM = '(?:0|[1-9][0-9]*)';
const PRE = '(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)';
const VERSION = new RegExp(`^${NUM}\\.${NUM}\\.${NUM}(?:-${PRE}(?:\\.${PRE})*)?$`);
const LICENSES = new Set(['CC0-1.0', 'CC-BY-4.0', 'CC-BY-SA-4.0', 'MIT', 'Apache-2.0', 'BSD-2-Clause', 'BSD-3-Clause']);
export const record = (v: unknown): v is Record<string, unknown> => !!v && typeof v === 'object' && !Array.isArray(v);
const fields = (v: object, allowed: string[]) => Object.keys(v).every(k => allowed.includes(k));
const blank = /^[\u0009-\u000d\u001c-\u0020\u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]*$/u;
const text = (v: unknown, max: number): v is string => typeof v === 'string' && !blank.test(v) && Array.from(v).length <= max && !/[\u0000-\u001f\ud800-\udfff]/u.test(v);
const hash = (v: unknown): v is string => typeof v === 'string' && HASH.test(v);
const id = (v: unknown): v is string => typeof v === 'string' && v.length <= 40 && ID.test(v) && !v.startsWith('user-');
const version = (v: unknown): v is string => typeof v === 'string' && v.length <= 80 && VERSION.test(v);
const finite = (v: unknown, min: number, max: number): v is number => typeof v === 'number' && Number.isFinite(v) && v >= min && v <= max;
const integer = (v: unknown, max: number) => finite(v, 1, max) && Number.isSafeInteger(v);
const unique = (v: unknown, max: number, check: (x: unknown) => boolean): v is string[] =>
  Array.isArray(v) && v.length <= max && v.every(check) && new Set(v).size === v.length;

function asset(value: unknown, prefix: string, extension: string, cap: number): value is MarketAsset {
  return record(value) && hash(value.sha256) && integer(value.size, cap) && value.url === `${prefix}${value.sha256}.${extension}`;
}
function authored(v: Record<string, unknown>): boolean {
  if (!text(v.author, 256) || typeof v.license !== 'string' || !LICENSES.has(v.license) || !text(v.source, 2048) || !version(v.version) || !version(v.minApp)) return false;
  try { const url = new URL(v.source); return /^https:\/\/[^/\\]/.test(v.source) && url.protocol === 'https:' && !!url.hostname && !url.username && !url.password; }
  catch { return false; }
}
function instant(v: unknown): v is string {
  if (typeof v !== 'string' || !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{3})?Z$/.test(v) || !Number.isFinite(Date.parse(v))) return false;
  return new Date(v).toISOString() === (v.includes('.') ? v : v.replace('Z', '.000Z'));
}
function withdrawn(v: unknown): v is Withdrawal[] {
  if (!Array.isArray(v) || v.length > 4000) return false;
  const identity = 'id';
  const seen = new Set<string>();
  return v.every(row => {
    if (!record(row) || !fields(row, [identity, 'version', 'reason']) ||
        !id(row.id) ||
        !version(row.version) || !text(row.reason, 1000)) return false;
    const key = `${row[identity]}@${row.version}`;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}
export const withdrawalKey = (row: Withdrawal) => `${row.id}@${row.version}`;
export const entries = (catalog: Catalog): PetEntry[] => catalog.pets;
export const entryId = (entry: PetEntry) => entry.id;
export const revoked = (catalog: Catalog, name: string, ver?: string) => catalog.withdrawn.some(w =>
  w.id === name && (ver === undefined || w.version === ver));

export function validatePetCatalog(value: unknown, kind: CatalogKind): value is Catalog {
  if (!record(value) || !fields(value, ['schema', 'generatedAt', kind, 'withdrawn']) || value.schema !== 1 ||
      !instant(value.generatedAt) || !withdrawn(value.withdrawn) ||
      !Array.isArray(value[kind]) || value[kind].length > 1000) return false;
  const seen = new Set<string>();
  for (const row of value[kind]) {
    if (!record(row) || !authored(row)) return false;
    const name = row.id;
    if (typeof name !== 'string' || seen.has(name)) return false;
    seen.add(name);
    if (value.withdrawn.some(w => w.id === name && w.version === row.version)) return false;
    if (!fields(row, ['id', 'title', 'author', 'license', 'source', 'version', 'minApp', 'url', 'sha256', 'size',
      'preview', 'pixelArt', 'risk', 'blockedVersions']) || !id(row.id)) return false;
    const prefix = `/market/pets/${row.id}/${row.version}/`;
    if (!asset(row, prefix, 'zip', ZIP_CAP) || !record(row.title) || !fields(row.title, ['zh', 'en']) ||
        !text(row.title.zh, 120) || !text(row.title.en, 120) || typeof row.pixelArt !== 'boolean' ||
        !record(row.preview) || !fields(row.preview, ['png', 'gif']) ||
        !asset(row.preview.png, prefix, 'png', PREVIEW_CAP) || !fields(row.preview.png, ['url', 'sha256', 'size']) ||
        !asset(row.preview.gif, prefix, 'gif', PREVIEW_CAP) || !fields(row.preview.gif, ['url', 'sha256', 'size']) ||
        !record(row.risk) || !fields(row.risk, ['level', 'flags']) || row.risk.level !== 'low' ||
        !unique(row.risk.flags, 2, x => x === 'data-only' || x === 'maintainer-reviewed') || row.risk.flags.length !== 2 ||
        !unique(row.blockedVersions, 1000, version) || row.blockedVersions.includes(String(row.version))) return false;
  }
  return true;
}
export { id as validPetId, version as validVersion, asset as validAsset };
