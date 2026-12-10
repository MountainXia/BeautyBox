import assert from 'node:assert/strict';
import { cp, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const site = process.argv[2];
if (!site) throw new Error('Usage: node web-trial/test-share-photo.mjs <built Pages directory>');
const temp = await mkdtemp(path.join(tmpdir(), 'beautybox-share-photo-'));
try {
  await cp(path.join(site, 'web-trial'), temp, { recursive: true });
  await writeFile(path.join(temp, 'package.json'), '{"type":"module"}');
  const { renderShareCardToPng } = await import(pathToFileURL(path.join(temp, 'js/shareCard.js')));
  const card = { showPhoto: true, name: '测试分享图', lookDate: '2026-12-10', chips: [],
    productLines: [], footerLeft: '妆匣' };
  const drawings = [];
  const pngs = [];
  globalThis.document = {
    createElement() {
      const canvas = {
        getContext: () => new Proxy({
          measureText: (value) => ({ width: String(value).length * 10 }),
          drawImage: (...args) => drawings.push(args),
          createLinearGradient: () => ({ addColorStop() {} }),
        }, { get: (target, key) => target[key] ?? (() => {}) }),
        toBlob(callback) {
          pngs.push({ width: canvas.width, height: canvas.height });
          callback(new Blob(['PNG fixture'], { type: 'image/png' }));
        },
      };
      return canvas;
    },
  };
  globalThis.Image = class ImageFixture {
    set src(spec) {
      if (spec === 'broken') {
        queueMicrotask(() => this.onerror());
      } else {
        [this.naturalWidth, this.naturalHeight] = spec.split('x').map(Number);
        queueMicrotask(() => this.onload());
      }
    }
  };
  for (const [width, height] of [[300, 600], [600, 300], [600, 600], [100, 1500]]) {
    const result = await renderShareCardToPng({ payload: card, coverAsset: { kind: 'idb' }, coverUrl: `${width}x${height}` });
    assert.equal(result.ok, true);
    const draw = drawings.pop();
    assert.equal(draw.length, 5, 'draw the whole source photo');
    const [, x, y, drawnWidth, drawnHeight] = draw;
    assert.ok(Math.abs(drawnWidth / drawnHeight - width / height) < 1e-10);
    assert.ok(x >= 68 && x + drawnWidth <= 682 + 1e-9);
    const png = pngs.pop();
    assert.ok((y + drawnHeight) * 2 < png.height, 'leave space for text and footer');
  }
  for (const payload of [card, { ...card, showPhoto: false }]) {
    const fallback = await renderShareCardToPng({ payload, coverAsset: { kind: 'idb' }, coverUrl: 'broken' });
    assert.equal(fallback.ok, true);
    assert.equal(drawings.length, 0);
  }
  console.log('Web share photo verified: complete source, undistorted aspect ratio, card bounds and optional photo');
} finally {
  await rm(temp, { recursive: true, force: true });
}
