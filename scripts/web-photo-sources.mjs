export async function applyWebPhotoSources(edit) {
  const pickerImport = "import { bindPhotoPicker, renderPhotoPicker } from '../../photo-picker.js';\n";
  const picker = (id, multiple = false) => '${renderPhotoPicker(' + JSON.stringify(id) +
    (multiple ? ', { multiple: true }' : '') + ')}';
  const fileControl = (id) => new RegExp('<label class="btn btn-secondary btn-sm" style="cursor:pointer;">\\s*[^<]*\\s*<input[^>]*id="' +
    id + '"[^>]*>\\s*</label>');

  await edit('js/views/boxView.js', [
    [/^/, pickerImport],
    [fileControl('prod-file-input'), picker('product-form')],
    [fileControl('detail-upload-photo'), picker('product-detail')],
    ["      const fileInput = body.querySelector('#prod-file-input');\n", ''],
    ["      fileInput?.addEventListener('change', () => {\n        revokePreview();\n        const f = fileInput.files?.[0] || null;", `      bindPhotoPicker(body, 'product-form', ([f]) => {
        revokePreview();`],
    ["          if (fileInput) fileInput.value = '';\n", ''],
    ["          showFormError(errBox, err?.message || '保存产品失败，可到「我的 → 保存问题」看详情', toast);\n        }", `          showFormError(errBox, err?.message || '保存产品失败，可到「我的 → 保存问题」看详情', toast);
        } finally {
          if (newAssetId) await store.cleanupOrphanAsset(newAssetId).catch(() => {});
        }`],
    [/  container.querySelector\('#detail-upload-photo'\)\?\.addEventListener\('change', async \(e\) => \{[\s\S]*?(?=  container.querySelectorAll\('\[data-set-cover\]'\))/, `  let savingDetailPhoto = false;
  bindPhotoPicker(container, 'product-detail', async ([file]) => {
    const productId = viewState.selectedProductId;
    if (!productId || savingDetailPhoto) return;
    savingDetailPhoto = true;
    let asset;
    try {
      asset = await store.addImageFileAsset(file);
      const res = store.runPersistMutation('product_photo', () => {
        if (!store.state.products.some((product) => product.id === productId && !product.deletedAt)) {
          throw new Error('这款产品已不在妆匣，照片未保存到该产品。');
        }
        store.addProductPhoto(productId, asset.id);
        return { ok: true };
      });
      if (!res.ok) {
        toast(res.error);
        return;
      }
      toast('照片已保存');
      if (viewState.selectedProductId === productId) actions.rerender();
    } catch (err) {
      if (!err?.stage) {
        recordDiagnostic('unexpected_save_error', err, { entityType: 'product_photo', hasFile: true, fileSize: file.size });
      }
      toast(err?.message || '图片保存失败，可到「我的 → 保存问题」看详情');
    } finally {
      if (asset) await store.cleanupOrphanAsset(asset.id).catch(() => {});
      savingDetailPhoto = false;
    }
  });

`],
  ]);

  await edit('js/views/looksView.js', [
    [/^/, pickerImport],
    [fileControl('look-file-input'), picker('look', true)],
    [fileControl('wear-file'), picker('wear')],
    ["      const fileEl = body.querySelector('#wear-file');\n", ''],
    ["      fileEl?.addEventListener('change', () => {\n        revokePreview();\n        pendingFile = fileEl.files?.[0] || null;", `      bindPhotoPicker(body, 'wear', ([file]) => {
        revokePreview();
        pendingFile = file;`],
    ["        try {\n          let assetId = null;\n          if (pendingFile)", "        let assetId = null;\n        try {\n          if (pendingFile)"],
    ["          showFormError(errBox, err?.message || '保存持妆记录失败，可到「我的 → 保存问题」看详情', toast);\n        }", `          showFormError(errBox, err?.message || '保存持妆记录失败，可到「我的 → 保存问题」看详情', toast);
        } finally {
          if (assetId) await store.cleanupOrphanAsset(assetId).catch(() => {});
        }`],
  ]);

  await edit('js/views/dailyView.js', [
    [/^/, pickerImport],
    [fileControl('diary-files'), picker('diary', true)],
    ["  let selectedFiles = [];", "  const selectedFiles = [];\n  let saving = false;"],
    ["    onClose: revokePreviews,", "    onClose: revokePreviews,\n    beforeClose: () => !saving,"],
    ["        const photoAssetIds = [];\n        try {", `        if (saving) return;
        saving = true;
        const submit = e.target.querySelector('[type=submit]');
        submit.disabled = true;
        const photoAssetIds = [];
        try {`],
    ["          close();\n          toast('肌肤日记已保存');", "          saving = false;\n          close();\n          toast('肌肤日记已保存');"],
    ["          showFormError(errBox, err?.message || '日记没保存成功。可到「我的 → 保存问题」看详情。', toast);\n        }", `          showFormError(errBox, err?.message || '日记没保存成功。可到「我的 → 保存问题」看详情。', toast);
        } finally {
          for (const id of photoAssetIds) await store.cleanupOrphanAsset(id).catch(() => {});
          saving = false;
          submit.disabled = false;
        }`],
    ["      const filesEl = body.querySelector('#diary-files');\n", ''],
    ["      filesEl?.addEventListener('change', () => {\n        revokePreviews();\n        selectedFiles = [...(filesEl.files || [])];", `      const renderPreviews = () => {
        revokePreviews();`],
    [/\(u, idx\) => `<div class="upload-preview-chip"><img src="\$\{esc\(u\)\}" alt="日记附图 \$\{idx \+ 1\}" \/><\/div>`,/, `(u, idx) => \`<div class="stack-sm">
              <div class="upload-preview-chip"><img src="\${esc(u)}" alt="日记附图 \${idx + 1}" /></div>
              <button type="button" class="btn btn-secondary btn-sm" data-diary-remove-photo="\${idx}"
                aria-label="移除第 \${idx + 1} 张日记照片">移除</button>
            </div>\`,`],
    ["          .join('');\n      });\n\n      body.querySelector('#diary-form')", `          .join('');
      };
      bindPhotoPicker(body, 'diary', (files) => {
        if (saving) return;
        selectedFiles.push(...files);
        renderPreviews();
      });
      previewEl.addEventListener('click', (event) => {
        const remove = event.target.closest('[data-diary-remove-photo]');
        if (!remove || saving) return;
        selectedFiles.splice(Number(remove.dataset.diaryRemovePhoto), 1);
        renderPreviews();
      });

      body.querySelector('#diary-form')`],
  ]);
}
