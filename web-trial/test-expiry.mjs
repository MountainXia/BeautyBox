import assert from 'node:assert/strict';
import { cp, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import path from 'node:path';

const output = process.argv[2];
if (!output) throw new Error('Usage: node web-trial/test-expiry.mjs <built Pages directory>');
const temp = await mkdtemp(path.join(tmpdir(), 'beautybox-expiry-'));
try {
  await cp(path.join(output, 'web-trial'), temp, { recursive: true });
  await writeFile(path.join(temp, 'package.json'), '{"type":"module"}');
  const { deriveDualComputedExpiry, recommendExpiryForForm, deriveComputedExpiry, resolveExpiry,
    resolveItemExpiryForDisplay, expiryStatus, applyExpiryConfirmation, computeExpiryCandidates } =
    await import(pathToFileURL(path.join(temp, 'js/expiry.js')));

  const item = {
    status: 'in_use', manufactureDate: '2026-01-31', unopenedShelfMonths: 2,
    openedDate: '2026-03-01', paoMonths: 2,
  };
  assert.deepEqual(deriveComputedExpiry(item), {
    computedExpiryDate: '2026-03-31', expiryBasis: 'earlier',
    unopenedComputedExpiry: '2026-03-31', openedComputedExpiry: '2026-05-01',
  });
  assert.equal(resolveExpiry(item).date, '2026-03-31');
  assert.equal(expiryStatus(resolveItemExpiryForDisplay(item), '2026-04-01', 30).key, 'expired');
  assert.equal(resolveItemExpiryForDisplay({ ...item, unopenedShelfMonths: 12 }).date, '2026-05-01');
  assert.equal(resolveItemExpiryForDisplay({ ...item, paoMonths: null }).date, '2026-03-31');
  assert.equal(resolveItemExpiryForDisplay({ ...item, manufactureDate: null }).date, '2026-05-01');
  assert.equal(resolveItemExpiryForDisplay({ ...item, status: 'unopened', unopenedShelfMonths: 12 }).date, '2027-01-31');
  assert.equal(resolveItemExpiryForDisplay({ ...item, status: 'unrecorded' }).date, null);

  const packaging = { ...item, packagingExpDate: '2026-07-01' };
  assert.equal(deriveDualComputedExpiry(packaging).unopened.date, '2026-07-01');
  assert.equal(computeExpiryCandidates(packaging)[0].basis, 'packaging_exp');
  assert.equal(deriveComputedExpiry(packaging).computedExpiryDate, '2026-05-01');
  assert.equal(deriveComputedExpiry({ ...packaging, packagingExpDate: '2026-04-01' }).computedExpiryDate, '2026-04-01');
  const packageOnly = { status: 'unrecorded', packagingExpDate: '2026-09-15' };
  assert.equal(recommendExpiryForForm(deriveDualComputedExpiry(packageOnly), packageOnly.status).date, '2026-09-15');
  assert.equal(deriveComputedExpiry({ ...packageOnly, status: 'unopened' }).expiryBasis, 'packaging_exp');

  const unrecorded = { status: 'unrecorded', manufactureDate: '2026-01-31', unopenedShelfMonths: 2 };
  for (const status of ['', 'unrecorded']) {
    assert.equal(recommendExpiryForForm(deriveDualComputedExpiry(unrecorded), status).date, '2026-03-31');
  }
  assert.equal(recommendExpiryForForm(deriveDualComputedExpiry({ ...unrecorded, unopenedShelfMonths: null }), unrecorded.status).date, null);
  assert.equal(recommendExpiryForForm(deriveDualComputedExpiry({ ...item, openedDate: '2026-02-01', paoMonths: 1 }), 'unrecorded').date, '2026-03-31');
  assert.equal(recommendExpiryForForm(deriveDualComputedExpiry(item), 'in_use').date, '2026-03-31');
  assert.equal(recommendExpiryForForm(deriveDualComputedExpiry({ ...item, unopenedShelfMonths: 12 }), 'in_use').date, '2026-05-01');
  assert.equal(resolveItemExpiryForDisplay(unrecorded).date, null);
  assert.equal(resolveItemExpiryForDisplay({ ...unrecorded, confirmedExpiryDate: '2026-03-31' }).date, '2026-03-31');

  assert.equal(resolveItemExpiryForDisplay({ ...item, manufactureDate: null, paoMonths: null }).date, null);

  const previous = { ...item, confirmedExpiryDate: '2026-05-15', expiryConfirmedAt: '2026-03-01T00:00:00Z' };
  const changed = { ...previous, paoMonths: 1 };
  const confirmation = applyExpiryConfirmation(previous, changed, '2026-03-02T00:00:00Z');
  assert.deepEqual(confirmation, {
    confirmedExpiryDate: '2026-05-15',
    expiryConfirmedAt: '2026-03-01T00:00:00Z',
    expiryNeedsReconfirm: true,
  });
  assert.equal(resolveItemExpiryForDisplay({ ...changed, ...confirmation }).date, '2026-05-15');
  const { PrototypeStore } = await import(pathToFileURL(path.join(temp, 'js/store.js')));
  const data = new Map();
  const storage = { getItem: (key) => data.get(key), setItem: (key, value) => data.set(key, value) };
  const store = new PrototypeStore({ storage });
  const categoryId = 'cat-seed-l2_ln_cosmetic';
  const lensProduct = { categoryId, replacementCycle: 'monthly', specificationUnit: '片', specificationValue: '1' };
  const boxes = store.saveProductWithItems({
    productInput: lensProduct, quantity: 2, batchMode: 'per_item',
    itemInputs: [
      { status: 'in_use', lensEyeSide: 'left', lensPower: '-2.50', batchCode: 'L01',
        packagingExpDate: '2027-02-15', openedDate: '2027-01-20' },
      { status: 'in_use', lensEyeSide: 'right', lensPower: '-3.00', batchCode: 'R02',
        packagingExpDate: '2028-01-01', openedDate: '2027-02-18', confirmedExpiryDate: '2027-03-17' },
    ],
  });
  assert.ok(boxes.ok);
  let [left, right] = new PrototypeStore({ storage }).state.productItems;
  assert.notEqual(left.id, right.id);
  assert.equal(left.computedExpiryDate, '2027-02-15');
  assert.equal(right.computedExpiryDate, '2027-03-20');
  assert.equal(right.lensEyeSide, 'right');
  assert.equal(right.lensPower, '-3.00');
  assert.equal(right.batchCode, 'R02');
  assert.equal(resolveItemExpiryForDisplay(right).date, '2027-03-17');
  const editedCycle = store.saveProduct({ ...lensProduct, id: boxes.product.id, replacementCycle: 'biweekly' });
  assert.ok(editedCycle.ok);
  [left, right] = new PrototypeStore({ storage }).state.productItems;
  assert.equal(left.computedExpiryDate, '2027-02-03');
  assert.equal(right.computedExpiryDate, '2027-03-04');
  assert.equal(right.expiryNeedsReconfirm, true);
  assert.equal(right.confirmedExpiryDate, '2027-03-17');

  const invalid = store.saveProductWithItems({
    productInput: lensProduct, itemInputs: [{ lensPower: '-2.50/-3.00' }],
  });
  assert.equal(invalid.ok, false);
  assert.equal(store.state.productItems.length, 2);
  const unopened = store.saveProductWithItems({
    productInput: lensProduct, itemInputs: [{ status: 'unopened', manufactureDate: '2027-01-20', unopenedShelfMonths: 12 }],
  });
  assert.equal(unopened.items[0].computedExpiryDate, null);
  const daily = store.saveProductWithItems({
    productInput: { ...lensProduct, replacementCycle: 'daily', specificationValue: '10' },
    itemInputs: [{ status: 'in_use', packagingExpDate: '2028-01-01', openedDate: '2027-01-20' }],
  });
  assert.equal(daily.items[0].computedExpiryDate, '2028-01-01');
  const dailyOne = store.saveProductWithItems({
    productInput: { ...lensProduct, replacementCycle: 'daily' },
    itemInputs: [{ status: 'in_use', packagingExpDate: '2028-01-01', openedDate: '2027-01-20' }],
  });
  assert.equal(dailyOne.items[0].computedExpiryDate, '2027-01-20');
  const normal = store.saveProductWithItems({
    productInput: { categoryId: 'cat-seed-l2_ln_care', replacementCycle: 'daily' },
    itemInputs: [{ status: 'in_use', openedDate: '2027-01-20', paoMonths: 2 }],
  });
  assert.equal(normal.items[0].computedExpiryDate, '2027-03-20');
  assert.equal(normal.items[0].isLensBox, undefined);
  const ordinary = store.saveProductWithItems({
    productInput: { categoryId: 'cat-seed-l3_mk_base_foundation', customName: '包装日期测试' },
    quantity: 2, batchMode: 'per_item',
    itemInputs: [
      { status: 'unopened', manufactureDate: '2026-01-31', unopenedShelfMonths: '2',
        packagingExpDate: '2026-07-01', confirmedExpiryDate: '2026-08-01' },
      { ...packageOnly },
    ],
  });
  assert.ok(ordinary.ok);
  const [ordinaryFirst, ordinarySecond] = ordinary.items;
  const read = (id) => new PrototypeStore({ storage }).state.productItems.find((entry) => entry.id === id);
  assert.equal(read(ordinarySecond.id).packagingExpDate, '2026-09-15');
  assert.equal(read(ordinaryFirst.id).computedExpiryDate, '2026-07-01');
  assert.equal(resolveItemExpiryForDisplay(read(ordinaryFirst.id)).date, '2026-08-01');
  assert.equal(store.saveProductItem({ ...ordinaryFirst, packagingExpDate: '2026-02-30' }).ok, false);
  assert.equal(read(ordinaryFirst.id).packagingExpDate, '2026-07-01');
  assert.ok(store.saveProductItem({ ...ordinaryFirst, packagingExpDate: '2026-06-01' }).ok);
  const updated = read(ordinaryFirst.id);
  assert.equal(updated.computedExpiryDate, '2026-06-01');
  assert.equal(updated.confirmedExpiryDate, '2026-08-01');
  assert.equal(updated.expiryNeedsReconfirm, true);
  const { packagingExpDate, ...editWithoutPackaging } = updated;
  assert.ok(store.saveProductItem(editWithoutPackaging).ok);
  assert.equal(read(ordinaryFirst.id).packagingExpDate, '2026-06-01');
  assert.ok(store.saveProductItem({ ...updated, packagingExpDate: null }).ok);
  assert.equal(read(ordinaryFirst.id).packagingExpDate, null);
  assert.equal(read(ordinaryFirst.id).computedExpiryDate, '2026-03-31');
  assert.equal(read(ordinarySecond.id).packagingExpDate, '2026-09-15');
  console.log('Web expiry verified: earlier limit, package-date precedence, per-item edits, reload, unrecorded status and manual confirmation');
} finally {
  await rm(temp, { recursive: true, force: true });
}
