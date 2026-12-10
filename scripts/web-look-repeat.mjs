export async function applyWebLookRepeat(edit) {
  await edit('js/views/looksView.js', [
    ['      <button type="button" class="btn btn-soft btn-sm" data-looks-share="${esc(look.id)}">生成分享图</button>\n', ''],
    ['      <!-- 照片画廊 -->', `      <div class="row-wrap" role="group" aria-label="妆容操作">
        <button type="button" class="btn btn-secondary btn-sm" data-looks-repeat="\${esc(look.id)}">复刻这套妆</button>
        <button type="button" class="btn btn-soft btn-sm" data-looks-share="\${esc(look.id)}">生成分享图</button>
      </div>
      <!-- 照片画廊 -->`],
    ['lookId = null, onSaved }) {', 'lookId = null, repeatFrom = null, onSaved }) {'],
    ['  const existingItemIds = new Set(existingLinks.map((link) => link.productItemId).filter(Boolean));', `  const source = repeatFrom ? store.state.looks.find((look) => look.id === repeatFrom && !look.deletedAt) : null;
  const sourceLinks = source ? store.state.lookProductItems.filter((link) => link.lookId === source.id)
    .sort((a, b) => a.stepOrder - b.stepOrder) : [];
  const existingItemIds = new Set((source ? sourceLinks : existingLinks).map((link) => link.productItemId).filter(Boolean));`],
    ['  let isDirty = false;\n  let saving = false;', `  const availableIds = new Set(heldItems.map((item) => item.id));
  const unavailable = sourceLinks.filter((link) => !availableIds.has(link.productItemId));
  let isDirty = false;
  let saving = false;`],
    ["value=\"${esc(existing?.name || '')}\"", "value=\"${esc(existing?.name || source?.name || '')}\""],
    ['existing?.style || \'\'', "existing?.style || source?.style || ''"],
    ['existing?.scene || \'\'', "existing?.scene || source?.scene || ''"],
    ['(existing?.tags || []).join', '(existing?.tags || source?.tags || []).join'],
    ['existing?.durationMinutes ?? 20', "existing?.durationMinutes ?? (source ? '' : 20)"],
    ['        <label>这次用到了哪些产品？</label>', `        <label>这次用到了哪些产品？</label>
        ${'${'}unavailable.map((link) => \`
          <label class="field">
            <span>原用产品「\${esc(link.productNameSnapshot)}」目前不可用，可选替代品</span>
            <select class="select" data-repeat-replace="\${esc(link.id)}">
              <option value="">先跳过</option>
              \${heldItems.map((item) => {
                const product = store.state.products.find((entry) => entry.id === item.productId);
                const related = heldItems.filter((entry) => entry.productId === item.productId);
                const piece = related.length > 1 ? ' · 第 ' + (related.findIndex((entry) => entry.id === item.id) + 1) + ' 件' : '';
                return \`<option value="\${esc(item.id)}">\${esc((product?.name || '') + piece)}</option>\`;
              }).join('')}
            </select>
          </label>\`).join('')}`],
    ["    title: existing ? '编辑妆容记录' : '新增妆容记录',", "    title: source ? '复刻这套妆' : existing ? '编辑妆容记录' : '新增妆容记录',"],
    ['        const createdAssets = [];', `        const selectedItems = [...body.querySelectorAll('input[name="itemIds"]:checked')].map((element) => element.value);
        const replacements = new Map([...body.querySelectorAll('[data-repeat-replace]')]
          .map((element) => [element.dataset.repeatReplace, element.value]));
        const reuseItems = [];
        if (source) {
          for (const link of sourceLinks) {
            const replacement = replacements.get(link.id);
            const productItemId = replacement || (selectedItems.includes(link.productItemId) ? link.productItemId : null);
            if (!productItemId) continue;
            if (reuseItems.some((item) => item.productItemId === productItemId)) {
              showFormError(errBox, '同一件产品已用于另一个位置，请选择不同的替代品。', toast);
              saving = false;
              submit.disabled = false;
              photoControls.inert = false;
              return;
            }
            reuseItems.push({ productItemId, stepKey: link.stepKey });
          }
          for (const itemId of selectedItems) {
            if (!reuseItems.some((item) => item.productItemId === itemId)) reuseItems.push({ productItemId: itemId });
          }
        }
        const createdAssets = [];`],
    [/          const checkedItems = [^\n]+\n/, ''],
    ['            selectedItems: checkedItems,', '            selectedItems: source ? reuseItems : selectedItems,'],
    ['existingItemIds.has(item.id) === checkedItems.includes(item.id)', 'existingItemIds.has(item.id) === selectedItems.includes(item.id)'],
    ["  container.querySelector('[data-looks-edit]')?.addEventListener", `  container.querySelector('[data-looks-repeat]')?.addEventListener('click', (event) => {
    openLookFormSheet({
      store, sheet, dialog, toast,
      repeatFrom: event.currentTarget.dataset.looksRepeat,
      onSaved: (look) => {
        viewState.selectedLookId = look.id;
        actions.rerender();
      },
    });
  });

  container.querySelector('[data-looks-edit]')?.addEventListener`],
  ]);
}
