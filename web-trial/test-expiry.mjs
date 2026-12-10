import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import path from 'node:path';

const output = process.argv[2];
if (!output) throw new Error('Usage: node web-trial/test-expiry.mjs <built Pages directory>');
const source = await readFile(path.join(output, 'web-trial/js/expiry.js'), 'utf8');
const moduleURL = 'data:text/javascript;base64,' + Buffer.from(source).toString('base64');
const { deriveDualComputedExpiry, recommendExpiryForForm, deriveComputedExpiry, resolveExpiry, resolveItemExpiryForDisplay, expiryStatus, applyExpiryConfirmation } = await import(moduleURL);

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
console.log('Web expiry verified: earlier limit, incomplete inputs, unopened status and manual confirmation');
