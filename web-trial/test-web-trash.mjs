import assert from 'node:assert/strict';
import { cp, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const site = process.argv[2];
if (!site) throw new Error('Usage: node web-trial/test-web-trash.mjs <built Pages directory>');
const temp = await mkdtemp(path.join(tmpdir(), 'beautybox-trash-'));
try {
  await cp(path.join(site, 'web-trial'), temp, { recursive: true });
  await writeFile(path.join(temp, 'package.json'), '{"type":"module"}');
  const { PrototypeStore, STORAGE_KEY } = await import(pathToFileURL(path.join(temp, 'js/store.js')));
  const { assignRestoredPhotoIds } = await import(pathToFileURL(path.join(temp, 'backup-file.js')));
  const data = new Map();
  let failWrite = false;
  let failPhotoRemoval = false;
  const blobs = new Set(['shared', 'private-photo']);
  const options = {
    storage: {
      getItem: (key) => data.get(key),
      setItem(key, value) {
        if (failWrite) throw new Error('storage limit');
        data.set(key, value);
      },
    },
    mediaOps: { async deleteBlob(id) {
      if (failPhotoRemoval) throw new Error('temporary photo storage failure');
      blobs.delete(id);
    } },
  };
  let store = new PrototypeStore(options);
  const categoryId = 'cat-seed-l2_ln_cosmetic';
  function add(name, quantity) {
    const result = store.saveProductWithItems({ productInput: { categoryId, customName: name }, quantity });
    assert.ok(result.ok);
    return result;
  }
  const distinct = add('同款', 3);
  const sameName = add('同款', 1);
  const pid = distinct.product.id;
  const [first, second, third] = distinct.items.map(({ id }) => id);
  const item = (id) => store.state.productItems.find((row) => row.id === id);
  const product = (id) => store.state.products.find((row) => row.id === id);
  const now = Date.now();
  assert.ok(store.softDeleteProductItem(first, now).ok);
  assert.ok(store.softDeleteProductToTrash(pid, now).ok);
  assert.ok(item(second).deletedAt && item(third).deletedAt);
  assert.deepEqual(new Set(store.getWebTrash().map(({ key }) => key)),
    new Set(['product:' + pid, 'item:' + first]));
  store = new PrototypeStore(options);
  assert.ok(store.restoreWebTrash(['product:' + pid]).ok);
  assert.ok(item(first).deletedAt);
  assert.equal(item(second).deletedAt, null);
  assert.equal(item(third).deletedAt, null);
  assert.equal(product(sameName.product.id).deletedAt, null);
  assert.ok(store.softDeleteProductToTrash(pid, now).ok);
  assert.ok(store.restoreWebTrash(['item:' + first]).needsParents);
  assert.ok(product(pid).deletedAt);
  assert.ok(store.restoreWebTrash(['item:' + first], { includeParents: true }).ok);
  assert.equal(product(pid).deletedAt, null);
  assert.equal(item(first).deletedAt, null);
  assert.ok(item(second).deletedAt && item(third).deletedAt);
  assert.deepEqual(new Set(store.getWebTrash().map(({ key }) => key)),
    new Set(['item:' + second, 'item:' + third]));
  const look = store.saveLook({ name: '测试妆容', lookDate: '2026-12-08', productItemIds: [first] });
  assert.ok(look.ok);
  const lookId = look.look.id;
  store.state.mediaAssets.push({ id: 'shared', kind: 'idb' }, { id: 'private-photo', kind: 'idb' });
  store.state.productPhotos.push({ id: 'p1', productId: pid, assetId: 'shared' },
    { id: 'p2', productId: pid, assetId: 'private-photo' });
  store.state.lookPhotos.push({ id: 'l1', lookId, assetId: 'shared' });
  store.state.lookProductItems.push({ id: 'snap1', productItemId: second, lookId, productNameSnapshot: '历史原名' });
  store.state.productUsageLogs.push({ id: 'log1', productItemId: second, usedDate: '2026-12-08', lensBoxLabel: '左眼原始盒名' });
  store.persist();
  assert.ok(store.softDeleteLook(lookId, now).ok);
  assert.ok(store.restoreWebTrash(['look:' + lookId, 'item:' + third]).ok);
  assert.equal(item(third).deletedAt, null);
  assert.equal(store.state.looks.find(({ id }) => id === lookId).deletedAt, null);
  assert.equal((await store.deleteWebTrash(['look:' + lookId])).ok, false);
  assert.ok(store.softDeleteLook(lookId, now).ok);
  assert.ok(store.softDeleteProductToTrash(pid, now).ok);
  const stale = new PrototypeStore(options);
  failWrite = true;
  assert.equal((await store.deleteWebTrash(['product:' + pid])).ok, false);
  assert.ok(product(pid).deletedAt);
  assert.ok(item(second).deletedAt);
  assert.equal(blobs.size, 2);
  failWrite = false;
  failPhotoRemoval = true;
  assert.ok((await store.deleteWebTrash(['product:' + pid])).ok);
  assert.equal(product(pid), undefined);
  assert.equal(item(second), undefined);
  assert.equal(store.state.lookProductItems.find(({ id }) => id === 'snap1').productNameSnapshot, '历史原名');
  assert.equal(store.state.lookProductItems.find(({ id }) => id === 'snap1').productItemId, null);
  assert.equal(store.state.productUsageLogs[0].lensBoxLabel, '左眼原始盒名');
  assert.equal(store.state.productUsageLogs[0].productItemId, null);
  assert.ok(blobs.has('shared'), 'a photo referenced by another trashed record is retained');
  assert.deepEqual(store.state.trashPendingAssets, ['private-photo']);
  assert.equal(assignRestoredPhotoIds(store.state, new Map(), 'restored').state.trashPendingAssets, undefined);
  assert.equal(stale.restoreWebTrash(['product:' + pid]).ok, false);
  failPhotoRemoval = false;
  store = new PrototypeStore(options);
  assert.equal((await store.purgeExpiredTrash(now + 7 * 86400000 - 1)).count, 0);
  assert.ok(!blobs.has('private-photo'));
  assert.ok(blobs.has('shared'));
  assert.equal((await store.purgeExpiredTrash(now + 7 * 86400000)).purgedLooks, 1);
  assert.equal(blobs.size, 0);
  assert.ok(product(sameName.product.id));

  const legacy = add('老版本删除记录', 2);
  const legacyFirst = legacy.items[0].id;
  const legacySecond = legacy.items[1].id;
  const date = new Date(now).toISOString();
  legacy.product.deletedAt = date;
  legacy.items[0].deletedAt = date;
  legacy.product.categoryId = 'retired-category';
  legacy.product.purgeAt = new Date(now + 7 * 86400000).toISOString();
  store.state.categories = [...store.state.categories, { id: 'retired-category', name: '停用分类' }];
  store.persist();
  store = new PrototypeStore(options);
  assert.equal(product(legacy.product.id).legacyCategory.name, '停用分类');
  assert.ok(store.restoreWebTrash(['item:' + legacyFirst], { includeParents: true }).ok);
  assert.equal(item(legacyFirst).deletedAt, null);
  assert.equal(item(legacySecond).deletedAt, date);
  assert.ok(store.softDeleteProductItem(legacyFirst, now).ok);
  assert.ok(!product(legacy.product.id).deletedAt, 'the last item leaves a zero-stock product');
  assert.equal(store.getItemsForProduct(legacy.product.id).length, 0);
  const raw = JSON.parse(data.get(STORAGE_KEY));
  raw.products = raw.products.filter(({ id }) => id !== legacy.product.id);
  data.set(STORAGE_KEY, JSON.stringify(raw));
  store = new PrototypeStore(options);
  assert.match(store.restoreWebTrash(['item:' + legacyFirst]).error, /所属产品已不存在/);
  assert.equal((await store.purgeExpiredTrash(now + 7 * 86400000)).purgedItems, 2);
  assert.equal(item(legacyFirst), undefined);
  console.log('Web trash verified: scoped deletion, exact and batch recovery, expiry, historical snapshots, shared photos and failed writes');
} finally {
  await rm(temp, { recursive: true, force: true });
}
