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
  const { buildShareCardPayload, renderShareCardToPng } = await import(pathToFileURL(path.join(temp, 'js/shareCard.js')));
  const card = { showPhoto: true, name: '测试分享图', lookDate: '2026-12-10', chips: [],
    productLines: [], footerLeft: '妆匣' };
  const drawings = [];
  const textDrawings = [];
  const pngs = [];
  globalThis.document = {
    createElement() {
      const canvas = {
        getContext: () => new Proxy({
          measureText: (value) => ({ width: String(value).length * 10 }),
          drawImage: (...args) => drawings.push(args),
          fillText: (value, x, y) => textDrawings.push({ value, x, y }),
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
  const rated = { name: '测试妆容', selfRating: 5, coordinationRating: 3, colorRating: 4, wearRating: 2,
    notesPrivate: '私人备注验收文本' };
  const ratings = ['整体满意度 ★★★★★', '妆容协调度 ★★★☆☆', '色彩表现 ★★★★☆', '持妆表现 ★★☆☆☆'];
  const payload = buildShareCardPayload({ look: rated, shareOpts: { showPhoto: false } });
  assert.deepEqual(payload.chips.map((chip) => chip.text), ratings);
  assert.equal(JSON.stringify(payload).includes(rated.notesPrivate), false);
  const partial = buildShareCardPayload({ look: { ...rated, colorRating: null, wearRating: null } });
  assert.deepEqual(partial.chips.map((chip) => chip.text), ratings.slice(0, 2));
  assert.deepEqual(buildShareCardPayload({ look: rated, shareOpts: { showRating: false } }).chips, []);
  textDrawings.length = 0;
  const png = await renderShareCardToPng({ payload });
  assert.ok(png.ok);
  const labels = textDrawings.filter(({ value }) => ratings.includes(value));
  assert.deepEqual(labels.map(({ value }) => value), ratings);
  assert.ok(labels.every(({ x, y, value }) => x + value.length * 10 <= 682 && y * 2 < pngs.at(-1).height));
  console.log('Web share photo verified: complete source, undistorted aspect ratio, card bounds and optional photo');
} finally {
  await rm(temp, { recursive: true, force: true });
}
