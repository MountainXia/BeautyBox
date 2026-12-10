export async function applyWebLookPhotos(edit) {
  await edit('js/views/looksView.js', [
    ["import { todayStr }", "import { mountLookPhotoEditor } from '../../look-photo-editor.js';\nimport { todayStr }"],
    [/  const existingItemIds = new Set\([\s\S]*?(?=  const activeProdIds)/, `  const existingLinks = store.state.lookProductItems.filter((link) => link.lookId === existing?.id);
  const existingItemIds = new Set(existingLinks.map((link) => link.productItemId).filter(Boolean));
  const originalPhotoIds = [...new Set([
    existing?.coverAssetId,
    ...store.state.lookPhotos.filter((photo) => photo.lookId === existing?.id)
      .sort((a, b) => a.sortOrder - b.sortOrder).map((photo) => photo.assetId),
  ].filter(Boolean))];

`],
    [/  let pendingFile = null;[\s\S]*?(?=  const bodyHtml =)/, `  const historicalLinks = existingLinks.filter((link) =>
    !heldItems.some((item) => item.id === link.productItemId));
  let isDirty = false;
  let saving = false;
  let photoEditor;

`],
    [/      <div class="field">\n        <label>妆容照片<\/label>[\s\S]*?\$\{renderSamplePickerGrid\(selectedSampleKey\)\}/, `      <div class="field" data-look-photo-editor>
        <label>妆容照片</label>
        <div class="row-wrap">
          <label class="btn btn-secondary btn-sm" style="cursor:pointer;">
            添加照片
            <input type="file" accept="image/*" multiple id="look-file-input" style="display:none;" />
          </label>
        </div>
        <div class="stack-sm" data-look-photo-list></div>
        ${'${'}renderSamplePickerGrid('')}
`],
    ['        <label>这次用到了哪些产品？</label>', `        <label>这次用到了哪些产品？</label>
        ${'${'}historicalLinks.map((link) =>
          \`<div class="muted-note">已保留历史产品：\${esc(link.productNameSnapshot)}</div>\`).join('')}`],
    ['    onClose: revokePreview,\n    beforeClose: () => {', `    onClose: () => photoEditor?.dispose(),
    beforeClose: () => {
      if (saving) return false;`],
    [/      const fileInput = body.querySelector\('#look-file-input'\);[\s\S]*?(?=      const styleInp)/, `      photoEditor = mountLookPhotoEditor(body.querySelector('[data-look-photo-editor]'), store, originalPhotoIds, () => {
        isDirty = true;
      });
`],
    [/      const updateUploadPreview = \(\) => \{[\s\S]*?(?=      form.addEventListener\('submit', async \(e\) => \{)/,
      "      form.addEventListener('input', () => { isDirty = true; });\n\n"],
    [/        const assetIds = \[\];\n\n        try \{[\s\S]*?(?=          const checkedItems)/, `        if (saving) return;
        saving = true;
        const submit = form.querySelector('[type=submit]');
        submit.disabled = true;
        const photoControls = form.querySelector('[data-look-photo-editor]');
        photoControls.inert = true;
        const createdAssets = [];
        let committed = false;
        try {
          const assetIds = await photoEditor.saveAssets(createdAssets);
`],
    [/            preservePhotos: Boolean\(existing &&[^\n]+\n/, "            retainedLinkIds: historicalLinks.map((link) => link.id),\n"],
    ["          isDirty = false;\n          close();\n          toast(existing", `          committed = true;
          for (const id of originalPhotoIds) {
            if (!assetIds.includes(id)) await store.cleanupOrphanAsset(id).catch(() => {});
          }
          isDirty = false;
          saving = false;
          close();
          toast(existing`],
    [/              hasFile: Boolean\(pendingFile\),\n              fileSize: pendingFile\?\.size \|\| 0,\n(?=[\s\S]{0,200}保存妆容失败)/, ''],
    ["          showFormError(errBox, err?.message || '保存妆容失败，可到「我的 → 保存问题」看详情', toast);\n        }", `          showFormError(errBox, err?.message || '保存妆容失败，可到「我的 → 保存问题」看详情', toast);
        } finally {
          if (!committed) {
            for (const id of createdAssets) await store.cleanupOrphanAsset(id).catch(() => {});
          }
          saving = false;
          submit.disabled = false;
          photoControls.inert = false;
        }`],
  ]);
  await edit('js/store.js', [
    ['      const replaceProducts = !input.id || !input.preserveProducts;', `      const replaceProducts = !input.id || !input.preserveProducts;
      const previousPhotos = this.state.lookPhotos.filter((photo) => photo.lookId === lookId);
      const previousLinks = this.state.lookProductItems.filter((link) => link.lookId === lookId);`],
    ["        this.state.lookPhotos.push({\n          id: uid('lp'),\n          lookId,\n          assetId: aid,",
      "        const original = previousPhotos.find((photo) => photo.assetId === aid);\n        this.state.lookPhotos.push({\n          id: original?.id ?? uid('lp'),\n          lookId,\n          assetId: aid,"],
    ['          capturedAt: now,\n          sortOrder: idx,', '          capturedAt: original?.capturedAt ?? now,\n          sortOrder: idx,'],
    [/      selectedItems.forEach\(\(sel, idx\) => \{[\s\S]*?(?=\n      return \{ ok: true, look:)/, `      if (replaceProducts) {
        const selectedIds = new Set(selectedItems.map((item) => typeof item === 'string' ? item : item.productItemId));
        const retainedIds = new Set(input.retainedLinkIds ?? []);
        const nextLinks = previousLinks.filter((link) => retainedIds.has(link.id) || selectedIds.has(link.productItemId));
        for (const itemId of selectedIds) {
          if (nextLinks.some((link) => link.productItemId === itemId)) continue;
          const snap = this.buildProductSnapshot(itemId);
          if (!snap) continue;
          const inputItem = selectedItems.find((item) => typeof item === 'object' && item.productItemId === itemId);
          nextLinks.push({ id: uid('lpi'), lookId, stepKey: inputItem?.stepKey || snap.categorySnapshot || '上妆', ...snap });
          const targetItem = this.state.productItems.find((item) => item.id === itemId);
          if (targetItem) targetItem.lastUsedAt = now;
        }
        nextLinks.forEach((link, index) => this.state.lookProductItems.push({ ...link, stepOrder: index + 1 }));
      }
`],
  ]);
}
