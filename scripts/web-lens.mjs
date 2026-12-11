export async function applyWebLens(edit) {
  await edit('js/expiry.js', [
    [/^/, "import { lensExpiryCandidates } from '../lens.js';\n"],
    ['export function deriveDualComputedExpiry(item) {', `export function deriveDualComputedExpiry(item) {
  if (item.isLensBox) return lensExpiryCandidates(item, { isValidDate, addDays, addMonths, isPositiveIntMonths });`],
    ['  const recommendation = recommendExpiry(deriveDualComputedExpiry(item || {}), item?.status);', `  if (item?.isLensBox) {
    return { source: item.computedExpiryDate ? 'computed' : 'none', date: item.computedExpiryDate ?? null,
      basis: item.expiryBasis, candidates: [] };
  }
  const recommendation = recommendExpiry(deriveDualComputedExpiry(item || {}), item?.status);`],
    ["'openedDate', 'paoMonths'];", "'openedDate', 'paoMonths', 'packagingExpDate'];"],
  ]);

  await edit('js/store.js', [
    [/^/, "import { isLensCategory, lensCycles, lensDates, lensEyeSides } from '../lens.js';\n"],
    ["  let missingReason = '缺少到期信息（可补充或直接填写确认到期日）';", `  if (item.isLensBox) {
    const missingReason = item.status === 'unopened' ? '缺包装到期日'
      : '请检查包装到期日、开封日期及更换周期';
    return { status, isPendingStatus: false, isIncompleteExpiry: true, isComplete: false,
      missingReason, shortMissingLabel: '缺到期信息', conflict };
  }
  let missingReason = '缺少到期信息（可补充或直接填写确认到期日）';`],
    ['    for (const item of state.productItems) {', `    const productsById = new Map(state.products.map((product) => [product.id, product]));
    for (const item of state.productItems) {
      const product = productsById.get(item.productId);
      if (isLensCategory(product?.categoryId)) {
        item.isLensBox = true;
        Object.assign(item, deriveComputedExpiry(lensDates(item, product)));
      }`],
    ['      Object.assign(item, deriveComputedExpiry(item));', '      if (!item.isLensBox) Object.assign(item, deriveComputedExpiry(item));'],
    ["      if (input.id && !existing) return { ok: false, error: '未找到要编辑的产品' };", `      if (input.id && !existing) return { ok: false, error: '未找到要编辑的产品' };
      if (existing && isLensCategory(existing.categoryId) && !isLensCategory(categoryId)
          && (existing.replacementCycle || this.state.productItems.some((item) => item.productId === existing.id &&
              (item.packagingExpDate || item.lensPower || item.batchCode || item.lensEyeSide && item.lensEyeSide !== 'unspecified')))) {
        return this.failValidation('product', 'categoryId', '这款产品已有美瞳记录，请保留美瞳分类。');
      }
      const replacementCycle = input.replacementCycle ?? existing?.replacementCycle;
      const cycle = isLensCategory(categoryId) && Object.hasOwn(lensCycles, replacementCycle) ? replacementCycle : null;`],
    ['        existing.categoryId = categoryId;', `        const previousCycle = existing.replacementCycle ?? null;
        const wasLens = isLensCategory(existing.categoryId);
        const wasSinglePiece = lensDates({}, existing).lensSinglePiece;
        existing.categoryId = categoryId;
        existing.replacementCycle = cycle;`],
    ['        existing.specificationCustomUnit = (input.specificationCustomUnit || \'\').trim();', `        existing.specificationCustomUnit = (input.specificationCustomUnit || '').trim();
        if (previousCycle !== cycle || wasLens !== isLensCategory(categoryId)
            || wasSinglePiece !== lensDates({}, existing).lensSinglePiece) {
          for (const item of this.state.productItems.filter((entry) => entry.productId === existing.id)) {
            item.isLensBox = isLensCategory(categoryId);
            Object.assign(item, deriveComputedExpiry(lensDates(item, existing)));
            if (item.confirmedExpiryDate && item.computedExpiryDate !== item.confirmedExpiryDate) {
              item.expiryNeedsReconfirm = true;
            }
          }
        }`],
    ['        categoryId,\n        subCategoryId,\n        name: resolvedName,', '        categoryId,\n        replacementCycle: cycle,\n        subCategoryId,\n        name: resolvedName,'],
    ['    item.manufactureDate ||', '    item.packagingExpDate ||\n      item.manufactureDate ||'],
    ['    const pendingItems = [];', `    const cycle = isLensCategory(categoryId) && Object.hasOwn(lensCycles, productInput.replacementCycle)
      ? productInput.replacementCycle : null;
    const pendingItems = [];`],
    ["        productId: 'pending',", "        productId: 'pending',\n        product: { categoryId, replacementCycle: cycle, specificationUnit: productInput.specificationUnit, specificationValue: productInput.specificationValue },"],
    ['      const createdItems = [];', '      product.replacementCycle = cycle;\n      const createdItems = [];'],
    ['_buildValidatedItemRecord({ productId, targetPrev = null, input, now })', '_buildValidatedItemRecord({ productId, product, targetPrev = null, input, now })'],
    ['    const draftDates = {\n      status,', `    const isLensBox = isLensCategory(product?.categoryId);
    const previousEyeSide = targetPrev?.lensEyeSide ?? 'unspecified';
    const lensEyeSide = input.lensEyeSide ?? previousEyeSide;
    const lensPower = String(input.lensPower ?? targetPrev?.lensPower ?? '').trim();
    const batchCode = String(input.batchCode ?? targetPrev?.batchCode ?? '').trim();
    const packagingInput = input.packagingExpDate === undefined ? targetPrev?.packagingExpDate : input.packagingExpDate;
    const packaging = checkDate(packagingInput, 'packagingExpDate', '包装标注到期日');
    if (!packaging.ok) return packaging;
    if (isLensBox && !Object.hasOwn(lensEyeSides, lensEyeSide)) {
      return this.failValidation('product_item', 'lensEyeSide', '请选择这盒适用的眼别。');
    }
    if (isLensBox && /[\\s/,，;；|]/u.test(lensPower)) {
      return this.failValidation('product_item', 'lensPower', '每盒只能填写一个度数。');
    }

    const draftDates = {
      status,
      isLensBox,
      packagingExpDate: packaging.value,`],
    ['    const computed = deriveComputedExpiry(draftDates);', '    const computed = deriveComputedExpiry(lensDates(draftDates, product));'],
    ['      paoMonths: pm.value,\n      unopenedComputedExpiry:', `      paoMonths: pm.value,
      packagingExpDate: packaging.value,
      ...(isLensBox ? { isLensBox, lensEyeSide, lensPower: lensPower || null,
        batchCode: batchCode || null } : {}),
      unopenedComputedExpiry:`],
    ['      productId: product.id,\n      targetPrev: prev,', '      productId: product.id,\n      product,\n      targetPrev: prev,'],
  ]);
}

export async function applyWebLensViews(edit) {
  await edit('js/views/boxView.js', [
    [/^/, "import { isLensCategory, lensCycles, lensDates, lensEyeSides } from '../../lens.js';\n"],
    ['import { categoryById, categoryLabel, matchesCategory, suggestedSpecificationUnit }',
      'import { categoryById, categoryLabel, categoryPath, matchesCategory, suggestedSpecificationUnit }'],
    ["  const catFilter = viewState.categoryId || 'all';", `  const catFilter = viewState.categoryId || 'all';
  const categoryProducts = activeProducts.filter((product) => matchesCategory(product.categoryId, catFilter));
  const lensScope = categoryPath(catFilter)[0]?.code === 'L1_LENS';
  const cycleFilter = lensScope ? (viewState.lensCycle || '') : '';
  const savedCycles = new Set(categoryProducts.map((product) => product.replacementCycle));
  const cycleOptions = lensScope
    ? Object.entries(lensCycles).filter(([code]) => savedCycles.has(code) || code === cycleFilter)
    : [];`],
    ['  const scopedRows = activeProducts\n    .filter((p) => {\n      if (!matchesCategory(p.categoryId, catFilter)) return false;', `  const scopedRows = categoryProducts
    .filter((p) => {
      if (cycleFilter && p.replacementCycle !== cycleFilter) return false;`],
    ['      <div class="row-between" style="gap:8px;align-items:center;">\n        <div class="chips-scroll" id="box-status-scroll"', `      \${cycleOptions.length ? \`
        <div class="row-wrap" role="group" aria-label="美瞳更换周期">
          \${[['', { label: '全部周期' }], ...cycleOptions].map(([code, { label }]) => \`
            <button type="button" class="chip \${cycleFilter === code ? 'is-active' : ''}"
              aria-pressed="\${cycleFilter === code}" data-box-lens-cycle="\${esc(code)}">\${esc(label)}</button>\`).join('')}
        </div>\` : ''}

      <div class="row-between" style="gap:8px;align-items:center;">
        <div class="chips-scroll" id="box-status-scroll"`],
    ['          viewState.categoryId = categoryId;', `          if (viewState.categoryId !== categoryId) viewState.lensCycle = '';
          viewState.categoryId = categoryId;`],
    ['      viewState.categoryId = el.dataset.boxCat;', `      viewState.lensCycle = '';
      viewState.categoryId = el.dataset.boxCat;`],
    ["    viewState.categoryId = 'all';", "    viewState.categoryId = 'all';\n    viewState.lensCycle = '';"],
    ["  container.querySelectorAll('[data-box-status]')", `  container.querySelectorAll('[data-box-lens-cycle]').forEach((button) => {
    button.addEventListener('click', () => {
      viewState.lensCycle = button.dataset.boxLensCycle;
      actions.rerender();
      container.querySelector(\`[data-box-lens-cycle="\${viewState.lensCycle}"]\`)?.focus();
    });
  });

  container.querySelectorAll('[data-box-status]')`],
    ["subtitle: [brand, catName, subCategoryName, prod.specification]", "subtitle: [brand, catName, subCategoryName, prod.specification, lensCycles[prod.replacementCycle]?.label]"],
    ['            <strong style="font-size:14px;">第 ${idx + 1} ${esc(unit)}</strong>', `            <strong style="font-size:14px;">第 \${idx + 1} \${esc(unit)}</strong>
            \${item.isLensBox ? \`<span class="pill">\${esc([lensEyeSides[item.lensEyeSide] || '未指定', item.lensPower, item.batchCode ? '批号 ' + item.batchCode : ''].filter(Boolean).join(' · '))}</span>\` : ''}`],
    ["    unopenedShelfMonths: '',", "    unopenedShelfMonths: '',\n    packagingExpDate: '',"],
    ['      <div class="field-row" style="margin-top:8px;">\n        <div class="field">\n          <label>生产日期</label>', `      \${draft.isLensBox ? \`
        <div class="field-row">
          <label class="field">适用眼别
            <select class="select" data-df="lensEyeSide">
              \${Object.entries(lensEyeSides).map(([id, name]) =>
                \`<option value="\${id}" \${draft.lensEyeSide === id ? 'selected' : ''}>\${name}</option>\`).join('')}
            </select>
          </label>
          <label class="field">度数（选填）
            <input class="input" data-df="lensPower" placeholder="例如 -2.50" value="\${esc(draft.lensPower || '')}" />
          </label>
          <label class="field">批号（选填）
            <input class="input" data-df="batchCode" value="\${esc(draft.batchCode || '')}" />
          </label>
        </div>\` : ''}
      <label class="field" style="margin-top:8px;">
        包装标注到期日（选填）
        <input class="input" type="date" data-df="packagingExpDate" value="\${esc(draft.packagingExpDate || '')}" />
      </label>
      <div class="field-row" style="margin-top:8px;">
        <div class="field">
          <label>生产日期</label>`],
    ['    const dual = deriveDualComputedExpiry({\n      manufactureDate:', `    const dual = deriveDualComputedExpiry({
      ...draft,
      packagingExpDate: box.querySelector('[data-df=packagingExpDate]')?.value || null,
      manufactureDate:`],
    ['  [mfgInput, shelfInput, openInput, usedUpInput, paoInput]', "  [mfgInput, shelfInput, openInput, usedUpInput, paoInput, box.querySelector('[data-df=packagingExpDate]')]"],
    ['      ${renderCategoryPicker()}', `      \${renderCategoryPicker()}
      <div class="field" data-lens-cycle-wrap style="display:none;">
        <label for="lens-cycle-field">美瞳更换周期（同款共用）</label>
        <select class="select" id="lens-cycle-field" name="replacementCycle">
          <option value="">未记录</option>
          \${Object.entries(lensCycles).map(([id, cycle]) =>
            \`<option value="\${id}" \${existing?.replacementCycle === id ? 'selected' : ''}>\${cycle.label}</option>\`).join('')}
        </select>
      </div>`],
    ['      const specCustomWrap = body.querySelector', `      const cycleEl = form.elements.replacementCycle;
      const lensProductDraft = () => ({
        categoryId: categoryInput.value, replacementCycle: cycleEl.value,
        specificationUnit: specUnitEl.value, specificationValue: specValueEl.value,
      });
      const showCycle = () => {
        const visible = isLensCategory(categoryInput.value);
        cycleEl.disabled = !visible;
        body.querySelector('[data-lens-cycle-wrap]').style.display = visible ? '' : 'none';
      };
      const specCustomWrap = body.querySelector`],
    ['      const renderDetailsSection = () => {', `      const renderDetailsSection = () => {
        const product = lensProductDraft();
        for (const draft of itemDrafts) {
          Object.assign(draft, { isLensBox: false, replacementCycle: null, lensSinglePiece: false });
          Object.assign(draft, lensDates(draft, product));
        }`],
    ['          updateNamePreview();\n        },\n      });', `          updateNamePreview();
          showCycle();
          if (detailsExpanded) renderDetailsSection();
        },
      });
      showCycle();
      for (const field of [cycleEl, specUnitEl, specValueEl]) {
        field.addEventListener('change', () => {
          if (detailsExpanded) renderDetailsSection();
        });
      }`],
    ["            categoryId: fd.get('categoryId'),", "            categoryId: fd.get('categoryId'),\n            replacementCycle: fd.get('replacementCycle'),"],
    ["  const draft = {\n    status: !existing || existing.status", `  const draft = lensDates({
    lensEyeSide: existing?.lensEyeSide || 'unspecified',
    lensPower: existing?.lensPower || '',
    batchCode: existing?.batchCode || '',
    packagingExpDate: existing?.packagingExpDate || '',
    status: !existing || existing.status`],
    ["    acquisitionCustomText: acqInit.acquisitionMethod?.customText || '',\n  };", "    acquisitionCustomText: acqInit.acquisitionMethod?.customText || '',\n  }, prod);"],
    ['          ...check.normalized,\n          purchasePriceInput: draft.purchasePriceInput,', `          ...check.normalized,
          lensEyeSide: draft.lensEyeSide,
          lensPower: draft.lensPower,
          batchCode: draft.batchCode,
          packagingExpDate: draft.packagingExpDate,
          purchasePriceInput: draft.purchasePriceInput,`],
    ["dualBefore.unopened.date || '未填写生产日期/未开封保质期'", "dualBefore.unopened.date || dualBefore.unopened.missingHint || '未填写生产日期/未开封保质期'"],
    ["            : recommendation ? `建议到期日：${recommendation}` : '暂时无法计算到期日。';", `            : recommendation ? \`建议到期日：\${recommendation}\` : '暂时无法计算到期日。';
          if (!openedBeforeMfg && item.isLensBox && dual.opened.missingHint) previewEl.textContent += '。' + dual.opened.missingHint;`],
    ['  const dualBefore = deriveDualComputedExpiry(item);', '  const dualBefore = deriveDualComputedExpiry(lensDates(item, prod));'],
    ['          ...item,\n          openedDate: openedBeforeMfg', '          ...lensDates(item, prod),\n          openedDate: openedBeforeMfg'],
    ['      const dual = deriveDualComputedExpiry(item);', `      const product = store.state.products.find((entry) => entry.id === item.productId);
      const dual = deriveDualComputedExpiry(lensDates(item, product));`],
  ]);
  await edit('js/views/boxView.js', [
    ['                <div>• 确认到期日：', `                \${item.isLensBox ? \`<div>包装到期日：\${esc(item.packagingExpDate || '未填')} ｜ 更换周期：\${esc(lensCycles[product?.replacementCycle]?.label || '未记录')}</div>\` : ''}
                <div>• 确认到期日：`],
  ]);
}
