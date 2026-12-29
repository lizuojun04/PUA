import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect, it } from 'vitest';
import { WorkshopArchive, strictJson } from '../src/workshop-archive';
import { metadata, PREVIEW_CONTRACT, previewUrl, validPreview, type PreviewSource } from '../src/workshop-common';
import { validatePack } from '../src/workshop-pack';
import { cropPng } from '../src/workshop-png';
import { checkPreviewRequest, derivePreview, validatePublicPng } from '../src/workshop-preview';

const directory = process.env.DSH_WORKSHOP_CONTRACT_OUT;
const fixtures: readonly { stem: string; kind: 'pet'; mode?: PreviewSource; width?: number; height?: number }[] = [
  { stem: 'pet', kind: 'pet' },
  { stem: 'pet-unicode', kind: 'pet' },
  { stem: 'pet-idle', kind: 'pet', mode: 'pet-idle', width: 2, height: 1 },
];
const digest = (bytes: Uint8Array) => createHash('sha256').update(bytes).digest('hex');

for (const fixture of fixtures) it.skipIf(directory === undefined)(`accepts exact Dart export ${fixture.stem}`, async () => {
  expect(directory, 'DSH_WORKSHOP_CONTRACT_OUT must name the App output directory').not.toBe('');
  const bytes = readFileSync(join(directory!, `${fixture.stem}.zip`));
  const meta = metadata(strictJson(readFileSync(join(directory!, `${fixture.stem}.metadata.json`)), 16 * 1024));
  expect(meta.kind).toBe(fixture.kind);
  expect(meta.previewSource).toBe(fixture.mode);
  expect(meta.size).toBe(bytes.length);
  expect(meta.sha256).toBe(digest(bytes));
  checkPreviewRequest(bytes, meta);
  const summary = validatePack(bytes, meta);
  expect(summary.files).toBeGreaterThan(0);
  const preview = await derivePreview(bytes, meta);
  if (fixture.mode === undefined) {
    expect(preview).toBeUndefined();
  } else {
    expect(preview).toBeDefined();
    const { descriptor, bytes: image } = preview!;
    expect(validPreview(descriptor, meta)).toBe(true);
    expect(descriptor).toEqual({
      path: previewUrl(meta, digest(image)), sha256: digest(image), size: image.length,
      width: fixture.width, height: fixture.height,
    });
    expect(validatePublicPng(image)).toMatchObject({
      width: fixture.width, height: fixture.height, pixels: fixture.width! * fixture.height!,
    });
    const zip = new WorkshopArchive(bytes, fixture.kind === 'pet' ? 256 : 1000);
      expect([...zip.files.keys()].sort()).toEqual(['idle.png', 'pack.json']);
      expect(cropPng(image, { x: 0, y: 0, width: 2, height: 1 })).toEqual(
        new Uint8Array([100, 80, 43, 255, 140, 80, 44, 255]));
  }
  console.info(`workshop-app-contract ${JSON.stringify({ fixture: fixture.stem,
    archive: { size: bytes.length, sha256: digest(bytes) }, preview: preview?.descriptor ?? null,
    validator: summary.validator })}`);
});
