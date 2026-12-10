import assert from 'node:assert/strict';
import { cp, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const site = process.argv[2];
if (!site) throw new Error('Usage: node web-trial/test-lens-usage.mjs <built Pages directory>');
const temp = await mkdtemp(path.join(tmpdir(), 'beautybox-lens-usage-'));
try {
  await cp(path.join(site, 'web-trial'), temp, { recursive: true });
  await writeFile(path.join(temp, 'package.json'), '{"type":"module"}');
  const { PrototypeStore } = await import(pathToFileURL(path.join(temp, 'js/store.js')));
  const { collectLensUsage, wearingEyes } = await import(pathToFileURL(path.join(temp, 'lens-usage.js')));
  const data = new Map();
  const storage = { getItem: (key) => data.get(key), setItem: (key, value) => data.set(key, value) };
  const store = new PrototypeStore({ storage });
  const categoryId = 'cat-seed-l2_ln_cosmetic';
  const lenses = store.saveProductWithItems({
    productInput: { categoryId, customName: '测试美瞳' }, quantity: 3, batchMode: 'per_item',
    itemInputs: [
      { status: 'in_use', openedDate: '2026-12-02', lensEyeSide: 'left', lensPower: '-2.50', batchCode: 'L1' },
      { status: 'in_use', openedDate: '2026-12-02', lensEyeSide: 'right', lensPower: '-3.00', batchCode: 'R1' },
      { status: 'unopened', lensEyeSide: 'both' },
    ],
  });
  assert.ok(lenses.ok);
  const [left, right, both] = lenses.items;
  const log = (item, wornEye, usedDate) => store.saveUsageLog({ productItemId: item.id, wornEye, usedDate });
  assert.deepEqual(wearingEyes(left), ['left']);
  assert.deepEqual(wearingEyes(right), ['right']);
  assert.deepEqual(wearingEyes(both), ['left', 'right']);
  assert.equal(log(left, 'right', '2026-12-03').ok, false);
  assert.equal(log(right, '', '2026-12-03').ok, false);
  assert.equal(log(both, 'both', '2026-12-03').ok, false);
  assert.equal(log(both, 'left', '2026-02-30').ok, false);
  const first = log(left, 'left', '2026-12-03');
  const second = log(left, 'left', '2026-12-03');
  assert.ok(first.ok && second.ok);
  assert.notEqual(first.log.id, second.log.id);
  assert.ok(log(left, 'left', '2026-12-04').ok);
  assert.ok(log(right, 'right', '2026-12-03').ok);
  assert.ok(log(both, 'right', '2026-12-04').ok);
  assert.ok(log(left, 'left', '2026-12-02').ok);
  assert.equal(store.state.productItems.find((item) => item.id === left.id).lastUsedAt, '2026-12-04T12:00:00Z');

  const normal = store.saveProductWithItems({ productInput: { categoryId: 'cat-seed-l2_ln_care' } });
  assert.ok(normal.ok);
  assert.ok(log(normal.items[0], '', '2026-12-03').ok);
  assert.ok(store.saveProduct({ id: lenses.product.id, categoryId, customName: '已改名' }).ok);
  assert.equal(store.softDeleteProductItem(right.id).ok, true);
  assert.equal(log(right, 'right', '2026-12-04').ok, false);
  const reopened = new PrototypeStore({ storage });
  const history = reopened.state.productUsageLogs;
  const totals = collectLensUsage(history);
  assert.deepEqual(totals.get(left.id), { count: 4, dates: new Set(['2026-12-02','2026-12-03','2026-12-04']) });
  assert.deepEqual(totals.get(right.id), { count: 1, dates: new Set(['2026-12-03']) });
  assert.equal(totals.has(normal.items[0].id), false);
  assert.match(history.find((entry) => entry.productItemId === left.id).lensBoxLabel, /测试美瞳 · 第 1 盒 · 左眼 · -2\.50 · 批号 L1/);
  assert.equal(history.find((entry) => entry.productItemId === both.id).wornEye, 'right');
  console.log('Web lens usage verified: eye validation, saved identity, repeated days, backdating and ordinary usage');
} finally {
  await rm(temp, { recursive: true, force: true });
}
