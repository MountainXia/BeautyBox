export async function applyWebLensUsage(edit) {
  await edit('js/store.js', [
    [/^/, "import { lensBoxLabel, wearingEyes } from '../lens-usage.js';\n"],
    ["    if (!isValidDate(usedDate)) return this.failValidation('usage_log', 'usedDate', '请选择有效使用日期');", `    if (!isValidDate(usedDate)) return this.failValidation('usage_log', 'usedDate', '请选择有效使用日期');
    const product = this.state.products.find((entry) => entry.id === item.productId);
    const lens = isLensCategory(product?.categoryId);
    const wornEye = input.wornEye || '';
    if (lens && (item.deletedAt || item.archivedAt || product.deletedAt || product.archivedAt || !isHeldStatus(item.status))) {
      return this.failValidation('usage_log', 'productItemId', '这盒已用完或移除，请另选一盒。');
    }
    if (lens && !wearingEyes(item).includes(wornEye)) {
      return this.failValidation('usage_log', 'wornEye', '请选这盒适用的佩戴眼别。');
    }`],
    ["        usedAt: \`${usedDate}T12:00:00Z\`,", `        ...(lens ? { wornEye, lensBoxLabel: lensBoxLabel(product, item, this.state.productItems) } : {}),
        usedAt: \`\${usedDate}T12:00:00Z\`,`],
    ['      this.state.productUsageLogs.unshift(log);\n      targetItem.lastUsedAt = now;', `      this.state.productUsageLogs.unshift(log);
      if (!lens || !targetItem.lastUsedAt || Date.parse(log.usedAt) > Date.parse(targetItem.lastUsedAt)) {
        targetItem.lastUsedAt = lens ? log.usedAt : now;
      }`],
    ["          title: prod ? prod.name : '已移除产品',", "          title: u.lensBoxLabel || (prod ? prod.name : '已移除产品'),"],
  ]);
  await edit('js/views/dailyView.js', [
    [/^/, "import { isLensCategory, lensEyeSides } from '../../lens.js';\nimport { lensBoxLabel, wearingEyes } from '../../lens-usage.js';\n"],
    ['        <button type="button" class="btn btn-soft btn-sm" data-daily-new-usage="1">+ 记使用</button>', `        <div class="row-wrap">
          <button type="button" class="btn btn-soft btn-sm" data-daily-new-wear>+ 记佩戴</button>
          <button type="button" class="btn btn-soft btn-sm" data-daily-new-usage="1">+ 记使用</button>
        </div>`],
    ["${esc(prod ? prod.name : '已移除产品')}", "${esc(u.lensBoxLabel || (prod ? prod.name : '已移除产品'))}"],
    ["${esc([brand, prod?.shade, u.scene].filter(Boolean).join(' · '))}", `${'${'}esc(u.wornEye ? [lensEyeSides[u.wornEye] + '佩戴', u.scene].filter(Boolean).join(' · ')
                      : [brand, prod?.shade, u.scene].filter(Boolean).join(' · '))}`],
    ['function openNewUsageSheet({ store, sheet, toast, defaultDate, onSaved }) {', `export function openNewUsageSheet({ store, sheet, toast, defaultDate, onSaved, lensOnly = false, selectedItemId = '' }) {`],
    [/((?:export )?function openNewUsageSheet\([^\n]+\n)[\s\S]*?(?=  sheet.open\(\{\n    title: '添加单品使用记录')/, `$1  const products = new Map(store.getActiveProducts().map((product) => [product.id, product]));
  const heldItems = store.state.productItems.filter((item) => {
    if (item.archivedAt || item.deletedAt || !isHeldStatus(item.status) || !products.has(item.productId)) return false;
    return !lensOnly || isLensCategory(products.get(item.productId).categoryId);
  });
`],
    ["    title: '添加单品使用记录',", "    title: lensOnly ? '记录美瞳佩戴' : '添加单品使用记录',"],
    [/                const p = store.state.products.find\(\(pr\) => pr.id === i.productId\);\n                return p \? `<option value="\$\{esc\(i.id\)\}">\$\{esc\(p.name\)\}（\$\{esc\(p.shade \|\| store.getCategoryName\(p.categoryId\)\)\}）<\/option>` : '';/,
      `                const p = products.get(i.productId);
                const label = isLensCategory(p.categoryId) ? lensBoxLabel(p, i, store.state.productItems)
                  : p.name + '（' + (p.shade || store.getCategoryName(p.categoryId)) + '）';
                return \`<option value="\${esc(i.id)}" \${selectedItemId === i.id ? 'selected' : ''}>\${esc(label)}</option>\`;`],
    ['        <div class="field-row">\n          <div class="field">\n            <label>使用日期', `        <label class="field" data-usage-eye-field style="display:none;">本次佩戴眼别
          <select class="select" name="wornEye"></select>
        </label>
        <div class="field-row">
          <div class="field">
            <label>\${lensOnly ? '佩戴日期' : '使用日期'}`],
    ["    onMount: (body, close) => {\n      body.querySelector('#usage-form')?.addEventListener('submit', (e) => {", `    onMount: (body, close) => {
      const form = body.querySelector('#usage-form');
      const boxPicker = form.elements.productItemId;
      const eye = form.elements.wornEye;
      const syncEye = () => {
        const item = heldItems.find((entry) => entry.id === boxPicker.value);
        const lens = isLensCategory(products.get(item?.productId)?.categoryId);
        eye.disabled = !lens;
        eye.closest('[data-usage-eye-field]').style.display = lens ? '' : 'none';
        const choices = lens ? wearingEyes(item) : [];
        eye.replaceChildren();
        if (choices.length !== 1) eye.add(new Option('请选择左眼或右眼', ''));
        for (const side of choices) eye.add(new Option(lensEyeSides[side], side));
      };
      boxPicker.addEventListener('change', syncEye);
      syncEye();
      form.addEventListener('submit', (e) => {`],
    ["          productItemId: fd.get('productItemId'),", "          productItemId: fd.get('productItemId'),\n          wornEye: fd.get('wornEye'),"],
    ["        toast('使用记录已保存');", "        toast(res.log.wornEye ? '佩戴记录已保存' : '使用记录已保存');"],
    ["  container.querySelectorAll('[data-daily-new-usage]').forEach", `  container.querySelector('[data-daily-new-wear]')?.addEventListener('click', () => {
    openNewUsageSheet({ store, sheet, toast, defaultDate: selectedDate, lensOnly: true, onSaved: () => actions.rerender() });
  });

  container.querySelectorAll('[data-daily-new-usage]').forEach`],
  ]);
  await edit('js/views/boxView.js', [
    [/^/, "import { collectLensUsage } from '../../lens-usage.js';\nimport { openNewUsageSheet } from './dailyView.js';\n"],
    ['  const renderItemCard = (item, idx) => {', `  const lensTotals = isLensCategory(prod.categoryId)
    ? collectLensUsage(store.state.productUsageLogs) : null;
  const renderItemCard = (item, idx) => {
    const worn = lensTotals?.get(item.id);
    const daysAfterOpening = item.openedDate && worn
      ? [...worn.dates].filter((date) => date >= item.openedDate).length : 0;`],
    ['            <div class="row-wrap" style="margin-top:6px;gap:8px;align-items:center;">\n              <button type="button" class="btn btn-secondary btn-sm" data-item-edit=', `            ${'${'}lensTotals ? \`<p class="muted-note" data-lens-wear-total>累计佩戴 \${worn?.count ?? 0} 次 · \${worn?.dates.size ?? 0} 天\${item.openedDate ? '（开封后有记录 ' + daysAfterOpening + ' 天）' : ''}</p>\` : ''}
            <div class="row-wrap" style="margin-top:6px;gap:8px;align-items:center;">
              <button type="button" class="btn btn-secondary btn-sm" data-item-edit=`],
    ['>+1 记使用</button>` : \'\')}', `>\${lensTotals ? '记佩戴' : '+1 记使用'}</button>\` : '')}`],
    ["      const res = store.saveUsageLog({\n        productItemId: el.dataset.itemUsage,", `      const item = store.state.productItems.find((entry) => entry.id === el.dataset.itemUsage);
      if (item?.isLensBox) {
        openNewUsageSheet({ store, sheet, toast, defaultDate: todayStr(), lensOnly: true, selectedItemId: item.id,
          onSaved: () => actions.rerender() });
        return;
      }
      const res = store.saveUsageLog({
        productItemId: el.dataset.itemUsage,`],
  ]);
}
