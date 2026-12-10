export async function applyWebTrash(edit) {
  await edit('js/store.js', [
    [/^/, "import { deleteTrash, listTrash, purgeTrash, restoreTrash, trashItem, trashProduct } from '../trash-model.js';\n"],
    ['    this.state = this.loadState();', `    this.webSavedState = this.storage?.getItem(this.backupStateKey);
    this.state = this.loadState();`],
    ['      assertBackupGeneration(this.storage, STORAGE_KEY, this.backupStateKey);\n      this.storage.setItem(this.backupStateKey, JSON.stringify(state));', `      this.assertCurrentWebState();
      const serialized = JSON.stringify(state);
      this.storage.setItem(this.backupStateKey, serialized);
      this.webSavedState = serialized;`],
    ['    state.categories = categories;\n    if (!Array.isArray(state.products))', `    const previousCategories = Array.isArray(state.categories) ? state.categories : [];
    const previousCategoryNames = new Map(previousCategories.map(({ id, name }) => [id, name]));
    state.categories = categories;\n    if (!Array.isArray(state.products))`],
    ['      migrateProductCategory(prod);', `      const previousCategoryName = previousCategoryNames.get(prod.categoryId);
      migrateProductCategory(prod);
      if (prod.categoryNeedsReview && previousCategoryName && !prod.legacyCategory?.name) {
        prod.legacyCategory = { ...prod.legacyCategory, name: previousCategoryName };
      }`],
    ["  persist(entityType = 'state') {", `  assertCurrentWebState() {
    assertBackupGeneration(this.storage, STORAGE_KEY, this.backupStateKey);
    if (this.storage && this.storage.getItem(this.backupStateKey) !== this.webSavedState) {
      throw new Error('另一个页面已更新资料，请刷新后再操作。');
    }
  }

  persist(entityType = 'state') {`],
    [/  softDeleteProductToTrash\(productId, now = new Date\(\)\) \{[\s\S]*?(?=  toggleArchiveProduct\()/, `  softDeleteProductToTrash(productId, now = new Date()) {
    return trashProduct(this, productId, this._toNowMs(now), uid('trash'));
  }

  restoreProductFromTrash(productId) {
    return this.restoreWebTrash(['product:' + productId]);
  }

  async permanentlyDeleteProductFromTrash(productId) {
    return this.deleteWebTrash(['product:' + productId]);
  }

`],
    [/  softDeleteProductItem\(itemId\) \{[\s\S]*?(?=  archiveProductItem\()/, `  softDeleteProductItem(itemId, now = new Date()) {
    return trashItem(this, itemId, this._toNowMs(now));
  }

`],
    [/  restoreLookFromTrash\(lookId\) \{[\s\S]*?(?=  _collectLookAssetIds\()/, `  restoreLookFromTrash(lookId) {
    return this.restoreWebTrash(['look:' + lookId]);
  }

`],
    [/  async permanentlyDeleteLook\(lookId\) \{[\s\S]*?(?=  \/\*\*)/, `  async permanentlyDeleteLook(lookId) {
    return this.deleteWebTrash(['look:' + lookId]);
  }

`],
    [/  async purgeExpiredTrash\(now = new Date\(\)\) \{[\s\S]*?(?=  addWearReview\()/, `  getWebTrash() {
    return listTrash(this.state);
  }

  restoreWebTrash(keys, options) {
    return restoreTrash(this, keys, options);
  }

  deleteWebTrash(keys) {
    return deleteTrash(this, keys);
  }

  purgeExpiredTrash(now = new Date()) {
    return purgeTrash(this, this._toNowMs(now));
  }

`],
    ["u.lensBoxLabel || (prod ? prod.name : '已移除产品')", "u.lensBoxLabel || u.productNameSnapshot || (prod ? prod.name : '已移除产品')"],
  ]);

  const uiImport = "import { openTrashSheet } from '../../trash-ui.js';\n";
  await edit('js/views/meView.js', [
    [/^/, uiImport],
    [/  const trashProds = store.getTrashProducts\(\);\n  const trashLooks = store.getTrashLooks\(\);\n  const trashTotalCount = trashProds.length \+ trashLooks.length;/,
      '  const trashTotalCount = store.getWebTrash().length;'],
    ['打开最近删除（产品 ${trashProds.length} · 妆容 ${trashLooks.length}）', '打开最近删除'],
    [/  container.querySelector\('#me-open-trash'\)[\s\S]*?(?=  container.querySelectorAll\('\[data-me-sub\]'\))/, `  container.querySelector('#me-open-trash')?.addEventListener('click', () => {
    openTrashSheet({ store, sheet, dialog, toast, actions });
  });

`],
  ]);
  await edit('js/views/looksView.js', [
    [/^/, uiImport],
    ['<h2 class="section-title">妆容照片</h2>', `<h2 class="section-title">妆容照片</h2>
          \${((look.coverAssetId && !store.getAssetUrl(look.coverAssetId)) || photos.some(({ assetId }) => !store.getAssetUrl(assetId))) ? '<span class="muted-note">部分本机照片已找不到。</span>' : ''}`],
    [/  container.querySelector\('\[data-looks-open-trash\]'\)[\s\S]*?(?=  container.querySelector\('\[data-looks-trash-back\]'\))/, `  container.querySelector('[data-looks-open-trash]')?.addEventListener('click', () => {
    openTrashSheet({ store, sheet, dialog, toast, actions });
  });

`],
  ]);
  await edit('js/views/boxView.js', [
    ['<h2 class="section-title">产品照片（${photos.length}）</h2>', `<h2 class="section-title">产品照片（\${photos.length}）</h2>
            \${photos.some(({ assetId }) => !store.getAssetUrl(assetId)) ? '<div class="muted-note">部分本机照片已找不到。</div>' : ''}`],
    ["${existing?.categoryNeedsReview ? '<div class=\"field-help\">这条记录沿用旧品类，请确认正确品类后保存。</div>' : ''}",
      "${existing?.categoryNeedsReview ? `<div class=\"field-help\">这条记录沿用旧品类${existing.legacyCategory?.name ? '「' + esc(existing.legacyCategory.name) + '」' : ''}，可在这里更新品类。</div>` : ''}"],
    ['          store.softDeleteProductItem(target.id);', `          const result = store.softDeleteProductItem(target.id);
          if (!result.ok) { toast(result.error); return; }`],
    ['已移除这 1 件（不影响其他件和历史妆容）', '已将这 1 件移入最近删除（保留 7 天）'],
    ['已移除这 1 件，之前的妆容记录会保留', '已将这 1 件移入最近删除（保留 7 天）'],
    ['仅移除当前选中的这一件，不会删除同款其他件，也不会破坏关联的妆容里记下的产品信息。确认移除？',
      '这件库存将移入最近删除，保留 7 天。同款其他件和历史妆容会继续保留。'],
    ['移除后将进入「我的 → 最近删除」保留 7 天（7 天内可完整恢复，绝不覆盖后来新建的同款产品），妆容里记下的产品信息完整保留。',
      '将同时移入 ${store.getItemsForProduct(prodId).length} 件库存，在「我的 → 最近删除」保留 7 天。历史妆容仍保留当时的产品信息。'],
  ]);
  await edit('js/views/dailyView.js', [
    ["u.lensBoxLabel || (prod ? prod.name : '已移除产品')", "u.lensBoxLabel || u.productNameSnapshot || (prod ? prod.name : '已移除产品')"],
  ]);
  await edit('js/app.js', [
    [/\/\/ 启动时检查回收站[^\n]+\n[\s\S]*?(?=store.hydrateMedia\(\))/, `let checkingTrash = false;
async function checkExpiredTrash() {
  if (checkingTrash) return;
  checkingTrash = true;
  try {
    const result = await store.purgeExpiredTrash();
    if (result.ok && result.count > 0) {
      if (uiState.activeTab === 'me' || uiState.activeTab === 'looks') render();
      toast(\`已自动清理 \${result.count} 项到期记录\`);
    }
  } finally {
    checkingTrash = false;
  }
}

render();
showOnboardingIfNeeded();
void checkExpiredTrash();
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible') void checkExpiredTrash();
});
`],
  ]);
}
