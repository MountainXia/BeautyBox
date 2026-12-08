import assert from 'node:assert/strict';
import { cp, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const site = process.argv[2];
if (!site) throw new Error('Usage: node web-trial/test-taxonomy.mjs <built Pages directory>');
const temp = await mkdtemp(path.join(tmpdir(), 'beautybox-taxonomy-'));
try {
  await cp(path.join(site, 'web-trial'), temp, { recursive: true });
  await writeFile(path.join(temp, 'package.json'), '{"type":"module"}');
  const load = (name) => import(pathToFileURL(path.join(temp, name)));
  const {
    categories, categoryPath, categoryLabel, matchesCategory, searchCategories, migrateProductCategory,
    suggestedSpecificationUnit,
  } = await load('taxonomy.js');
  const { PrototypeStore, STORAGE_KEY, CATEGORY_SUBCATEGORIES, parseSpecificationParts } = await load('js/store.js');
  const { renderCategoryPicker } = await load('category-picker.js');
  const productPicker = renderCategoryPicker();
  assert.doesNotMatch(productPicker, /搜索品类|id="category-query"/);
  for (const level of [1, 2, 3]) assert.ok(productPicker.includes(`id="category-level-${level}"`));
  assert.match(renderCategoryPicker({ filter: true }), /搜索品类/);
  const id = (code) => categories.find((category) => category.code === code).id;
  const makeup = id('L1_MAKEUP');
  const base = id('L2_MK_BASE');
  const foundation = id('L3_MK_BASE_FOUNDATION');
  const blush = id('L2_MK_BLUSH');
  const lens = id('L2_LN_COSMETIC');

  assert.deepEqual([1, 2, 3].map((level) => categories.filter((category) => category.level === level).length), [9, 45, 93]);
  assert.equal(categories.filter((category) => category.selectable).length, 122);
  for (const category of categories) assert.equal(categoryPath(category.id).length, category.level, category.code);
  assert.equal(categoryLabel(foundation), '彩妆 › 底妆 › 粉底液');
  assert.ok(matchesCategory(foundation, makeup));
  assert.ok(matchesCategory(foundation, base));
  assert.ok(!matchesCategory(foundation, blush));
  assert.ok(searchCategories('彩妆 唇泥').some((category) => category.code === 'L3_MK_LIP_MUD'));
  assert.ok(searchCategories('指缘油').some((category) => category.level === 3));
  assert.equal(suggestedSpecificationUnit(foundation), 'ml');
  assert.equal(suggestedSpecificationUnit(id('L3_MK_SETTING_LOOSE')), 'g');
  assert.equal(suggestedSpecificationUnit(id('L3_SK_MK_SHEET')), '片');
  assert.equal(suggestedSpecificationUnit(lens), '片');
  assert.equal(categories.find((category) => category.id === lens).defaultUnit, '盒');
  assert.equal(suggestedSpecificationUnit(blush), '');
  assert.equal(suggestedSpecificationUnit(''), '');
  assert.deepEqual(parseSpecificationParts('10片'), { value: '10', unit: '片', customUnit: '' });

  for (const [categoryId, children] of Object.entries(CATEGORY_SUBCATEGORIES)) {
    for (const { id: subCategoryId } of children) {
      const migrated = { categoryId, subCategoryId };
      migrateProductCategory(migrated);
      assert.ok(!migrated.categoryNeedsReview, subCategoryId);
      assert.ok(categories.some((category) => category.id === migrated.categoryId && category.selectable), subCategoryId);
    }
  }
  for (const [subCategoryId, name, shade, expected] of [
    ['sub-lipglaze', '柔雾唇泥', '', 'L3_MK_LIP_MUD'],
    ['c1-sub-lipbalm', '润唇膏', '05', 'L3_MK_LIP_TINTED_BALM'],
    ['sub-sunscreen', '身体喷雾', '', 'L2_BD_SUNSCREEN'],
  ]) {
    const migrated = { subCategoryId, name, shade };
    migrateProductCategory(migrated);
    assert.equal(migrated.categoryId, id(expected));
  }

  const legacy = {
    id: 'old', name: '旧记录', categoryId: 'cat-base', subCategoryId: '',
    notesPrivate: '旧备注', quantityUnit: '组',
  };
  const lookLink = { productItemId: 'old-item', categorySnapshot: '旧历史分类' };
  const data = new Map([[STORAGE_KEY, JSON.stringify({
    version: 2, products: [legacy], lookProductItems: [lookLink],
    productItems: [{ id: 'old-item', productId: 'old' }],
  })]]);
  const storage = { getItem: (key) => data.get(key), setItem: (key, value) => data.set(key, value) };
  const store = new PrototypeStore({ storage });
  assert.equal(store.state.version, 3);
  assert.equal(store.state.products[0].id, legacy.id);
  assert.equal(store.state.products[0].notesPrivate, legacy.notesPrivate);
  assert.equal(store.state.products[0].quantityUnit, legacy.quantityUnit);
  assert.equal(store.state.products[0].categoryNeedsReview, true);
  assert.deepEqual(store.state.products[0].legacyCategory, { categoryId: 'cat-base', subCategoryId: '' });
  assert.deepEqual(store.state.lookProductItems, [lookLink]);
  for (const invalid of [makeup, base]) {
    assert.equal(store.saveProduct({ categoryId: invalid }).ok, false);
    assert.equal(store.saveProductWithItems({ productInput: { categoryId: invalid } }).ok, false);
  }
  for (const valid of [foundation, blush, lens]) {
    assert.equal(store.saveProductWithItems({ productInput: { categoryId: valid } }).ok, true);
  }
  assert.equal(store.saveProduct({ id: 'old', categoryId: foundation }).ok, true);
  const reloaded = new PrototypeStore({ storage });
  assert.equal(reloaded.state.products[0].categoryId, foundation);
  assert.equal(reloaded.state.products[0].categoryNeedsReview, undefined);
  assert.deepEqual(reloaded.state.lookProductItems, [lookLink]);
  assert.equal(reloaded.buildProductSnapshot('old-item').categorySnapshot, '彩妆 › 底妆 › 粉底液');
  console.log('Web taxonomy verified: 147 nodes, valid selection, descendant filters, legacy migration and snapshots');
} finally {
  await rm(temp, { recursive: true, force: true });
}
