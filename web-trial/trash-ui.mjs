import { esc } from './js/components/ui.js';
import { isLensCategory } from './lens.js';
import { lensBoxLabel } from './lens-usage.js';

const types = { product: '整款产品', item: '单件库存', look: '妆容' };

function rowTitle(row, state) {
  if (row.kind !== 'item') return row.record.name || types[row.kind];
  const { parent, record } = row;
  if (!parent) return '未找到所属产品的库存';
  if (isLensCategory(parent.categoryId)) return lensBoxLabel(parent, record, state.productItems);
  const ordinal = state.productItems.filter(({ productId }) => productId === parent.id)
    .findIndex(({ id }) => id === record.id) + 1;
  return [parent.name, '第 ' + ordinal + ' ' + (parent.quantityUnit || '件'),
    record.batchCode ? '批号 ' + record.batchCode : ''].filter(Boolean).join(' · ');
}

function rowHtml(row, state, selected) {
  const title = rowTitle(row, state);
  const canRestore = !row.expired && (row.kind !== 'item' || Boolean(row.parent));
  const remaining = row.expired ? '已到期' :
    row.remainingDays === null ? '到期日未知' : '剩 ' + row.remainingDays + ' 天';
  const note = row.kind !== 'item' ? '' : !row.parent ?
    '所属产品已不存在，无法恢复。' : row.parent.deletedAt ? '所属产品也在回收站。' : '';
  return `<article class="card stack">
    <label class="row" style="align-items:flex-start;">
      <input type="checkbox" data-trash-select value="${esc(row.key)}" ${selected ? 'checked' : ''} ${canRestore ? '' : 'disabled'}>
      <span><strong>${esc(title)}</strong><br><span class="muted-note">${types[row.kind]} · ${remaining}</span></span>
    </label>
    ${note ? `<div class="muted-note">${note}</div>` : ''}
    <div class="row" style="flex-wrap:wrap;">
      ${canRestore ? `<button type="button" class="btn btn-soft btn-sm" data-trash-restore="${esc(row.key)}">恢复</button>` : ''}
      <button type="button" class="btn btn-danger btn-sm" data-trash-delete="${esc(row.key)}">彻底删除</button>
    </div>
  </article>`;
}

export function openTrashSheet({ store, sheet, dialog, toast, actions }) {
  const selected = new Set();
  sheet.open({
    title: '最近删除（7 天回收站）',
    bodyHtml: '<div class="stack" data-trash-list></div>',
    onMount(body) {
      const list = body.querySelector('[data-trash-list]');
      const status = { busy: false };
      function render() {
        const rows = store.getWebTrash();
        const keys = new Set(rows.map(({ key }) => key));
        for (const key of selected) if (!keys.has(key)) selected.delete(key);
        list.innerHTML = rows.length ? `
          <div class="row" style="flex-wrap:wrap;">
            <button type="button" class="btn btn-soft btn-sm" data-trash-restore-selected ${selected.size ? '' : 'disabled'}>恢复所选${selected.size ? '（' + selected.size + '）' : ''}</button>
            <button type="button" class="btn btn-danger btn-sm" data-trash-clear>清空回收站</button>
          </div>
          ${rows.map((row) => rowHtml(row, store.state, selected.has(row.key))).join('')}
        ` : '<p class="muted-note">回收站是空的。</p>';
      }

      list.addEventListener('change', (event) => {
        const input = event.target.closest('[data-trash-select]');
        if (!input || status.busy) return;
        if (input.checked) selected.add(input.value);
        else selected.delete(input.value);
        const restore = list.querySelector('[data-trash-restore-selected]');
        restore.disabled = !selected.size;
        restore.textContent = '恢复所选' + (selected.size ? '（' + selected.size + '）' : '');
      });

      list.addEventListener('click', async (event) => {
        const button = event.target.closest('button');
        if (!button || status.busy) return;
        const rows = store.getWebTrash();
        const clearing = button.hasAttribute('data-trash-clear');
        const deleting = clearing || button.hasAttribute('data-trash-delete');
        const keys = clearing ? rows.map(({ key }) => key) :
          button.hasAttribute('data-trash-restore-selected') ? [...selected] :
          [button.dataset.trashDelete || button.dataset.trashRestore].filter(Boolean);
        if (!keys.length) return;

        status.busy = true;
        try {
          let result;
          if (deleting) {
            const row = rows.find(({ key }) => key === keys[0]);
            if (!row) return;
            const confirmed = await dialog.confirm({
              title: clearing ? '清空回收站' : '彻底删除',
              message: clearing ? `确定彻底删除回收站中的 ${keys.length} 项吗？此操作无法撤销。` :
                `确定彻底删除「${rowTitle(row, store.state)}」吗？${row.kind === 'product' ? '这会同时清理该产品下的全部库存。' : ''}此操作无法撤销。`,
              confirmLabel: clearing ? '清空回收站' : '彻底删除',
              danger: true,
            });
            if (!confirmed) return;
            result = await store.deleteWebTrash(keys);
          } else {
            result = store.restoreWebTrash(keys);
            if (result.needsParents) {
              const confirmed = await dialog.confirm({
                title: '同时恢复所属产品？',
                message: `「${result.parents.join('、')}」也在回收站。确认后将恢复所属产品及你选中的库存，其他库存继续保留在回收站。`,
                confirmLabel: '确认恢复',
              });
              if (!confirmed) return;
              result = store.restoreWebTrash(keys, { includeParents: true });
            }
          }
          if (!result.ok) {
            toast(result.error || '操作失败，请重试。');
            return;
          }
          keys.forEach((key) => selected.delete(key));
          toast(deleting ? `已彻底删除 ${result.count} 项` : `已恢复 ${result.count} 项`);
          actions.rerender();
        } finally {
          status.busy = false;
          render();
        }
      });
      render();
    },
  });
}
