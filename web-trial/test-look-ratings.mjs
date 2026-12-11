import assert from 'node:assert/strict';
import { cp, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const site = process.argv[2];
if (!site) throw new Error('Usage: node web-trial/test-look-ratings.mjs <built Pages directory>');
const temp = await mkdtemp(path.join(tmpdir(), 'beautybox-look-ratings-'));
try {
  await cp(path.join(site, 'web-trial'), temp, { recursive: true });
  await writeFile(path.join(temp, 'package.json'), '{"type":"module"}');
  const { PrototypeStore } = await import(pathToFileURL(path.join(temp, 'js/store.js')));
  const { openLookFormSheet, renderLooksView } = await import(pathToFileURL(path.join(temp, 'js/views/looksView.js')));
  const data = new Map();
  const storage = { getItem: (key) => data.get(key), setItem: (key, value) => data.set(key, value) };
  const store = new PrototypeStore({ storage });
  const product = store.saveProductWithItems({
    productInput: { categoryId: 'cat-seed-l3_mk_base_foundation', customName: '原来的名字' },
  });
  assert.ok(product.ok);
  const dates = { lookDate: '2026-12-10' };
  const saved = store.saveLook({
    ...dates, name: '评分测试', selfRating: '4', coordinationRating: '2', colorRating: '', wearRating: '5',
    assetIds: ['cover', 'detail'], selectedItems: [product.items[0].id],
  });
  assert.ok(saved.ok);
  const scores = (look) => [look.selfRating, look.coordinationRating, look.colorRating, look.wearRating];
  assert.deepEqual(scores(saved.look), [4, 2, null, 5]);
  let header;
  const page = renderLooksView({
    store, viewState: { selectedLookId: saved.look.id },
    ctx: { setHeader: (value) => { header = value; } },
  });
  assert.match(header.actionsHtml, /data-looks-edit/);
  assert.doesNotMatch(header.actionsHtml, /data-looks-(repeat|share)/);
  assert.match(page, /aria-label="妆容操作"[\s\S]*data-looks-repeat[\s\S]*data-looks-share/);

  const previousPhotos = structuredClone(store.state.lookPhotos);
  const previousLinks = structuredClone(store.state.lookProductItems);
  assert.ok(store.saveProduct({ id: product.product.id, categoryId: 'cat-seed-l3_mk_base_foundation', customName: '现在的名字' }).ok);

  const edited = store.saveLook({
    ...dates, id: saved.look.id, name: saved.look.name, selfRating: '', coordinationRating: '2',
    colorRating: '3', wearRating: '5', assetIds: ['cover'], selectedItems: [],
    preservePhotos: true, preserveProducts: true,
  });
  assert.ok(edited.ok);
  const reopened = new PrototypeStore({ storage });
  assert.deepEqual(scores(reopened.state.looks.find((look) => look.id === saved.look.id)), [null, 2, 3, 5]);
  assert.deepEqual(reopened.state.lookPhotos, previousPhotos);
  assert.deepEqual(reopened.state.lookProductItems, previousLinks);
  assert.equal(reopened.state.lookProductItems[0].productNameSnapshot, '原来的名字');
  const unrated = reopened.saveLook({ ...dates, name: '整篇不评分' });
  assert.deepEqual(scores(unrated.look), [null, null, null, null]);
  const addedProduct = reopened.saveProductWithItems({
    productInput: { categoryId: 'cat-seed-l3_mk_base_foundation', customName: '后加的产品' },
  });
  assert.ok(addedProduct.ok);
  const changed = reopened.saveLook({
    ...dates, id: saved.look.id, name: saved.look.name, assetIds: ['detail', 'new-image'],
    selectedItems: [addedProduct.items[0].id], retainedLinkIds: [previousLinks[0].id],
  });
  assert.ok(changed.ok);
  const afterChange = new PrototypeStore({ storage });
  assert.equal(afterChange.state.looks.find((look) => look.id === saved.look.id).coverAssetId, 'detail');
  assert.deepEqual(afterChange.state.lookPhotos.map(({ assetId }) => assetId), ['detail', 'new-image']);
  assert.equal(afterChange.state.lookPhotos[0].id, previousPhotos[1].id);
  assert.deepEqual(afterChange.state.lookProductItems.map(({ productNameSnapshot }) => productNameSnapshot),
    ['原来的名字', '后加的产品']);
  const { renderHomeView } = await import(pathToFileURL(path.join(temp, 'js/views/homeView.js')));
  const recentStore = new PrototypeStore();
  const home = () => renderHomeView({ store: recentStore, ctx: { setHeader() {} } });
  assert.match(home(), /data-home-save-look-photo/);
  let sheetConfig;
  const sheet = { open: (options) => { sheetConfig = options; } };
  openLookFormSheet({ store: recentStore, sheet, photoOnly: true });
  assert.equal(sheetConfig.title, '先存一张妆照');
  assert.match(sheetConfig.bodyHtml, /data-photo-picker="look"/);
  assert.match(sheetConfig.bodyHtml, /name="lookDate"/);
  assert.doesNotMatch(sheetConfig.bodyHtml, /name="durationMinutes"|name="selfRating"|data-pick-sample/);
  openLookFormSheet({ store: recentStore, sheet });
  assert.match(sheetConfig.bodyHtml, /name="durationMinutes"|name="selfRating"/);

  const older = recentStore.saveLook({ name: '较早的妆', lookDate: '2026-12-03' }).look;
  const newer = recentStore.saveLook({ name: '较新的妆', lookDate: '2026-12-04' }).look;
  recentStore.saveLook({ id: older.id, name: '编辑过的旧妆', lookDate: older.lookDate });
  assert.match(home(), new RegExp('data-home-recent-look data-home-look="' + newer.id + '"'));
  assert.ok(recentStore.softDeleteLook(newer.id).ok);
  assert.match(home(), new RegExp('data-home-recent-look data-home-look="' + older.id + '"'));
  assert.ok(recentStore.softDeleteLook(older.id).ok);
  assert.match(home(), /data-home-save-look-photo/);
  console.log('Web look ratings verified: independent optional ratings, relaunch, existing photos and product snapshots');
} finally {
  await rm(temp, { recursive: true, force: true });
}
