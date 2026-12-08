import { esc } from './js/components/ui.js';
import { categoryById, categoryChildren, categoryLabel, categoryPath, searchCategories } from './taxonomy.js';

export function renderCategoryPicker({ filter = false } = {}) {
  return `
    <fieldset class="stack-sm" style="min-inline-size:0;margin:0;padding:0;border:0;"
      aria-label="${filter ? '筛选品类' : '选择产品分类'}" data-category-picker>
      <input type="hidden" name="categoryId">
      ${filter ? `<div class="field">
        <label for="category-query">搜索品类</label>
        <input class="input" id="category-query" type="search" placeholder="例如：唇泥、气垫、指缘油" autocomplete="off">
      </div>
      <div data-category-results hidden>
        <label for="category-results">搜索结果</label>
        <select class="select" id="category-results"></select>
      </div>` : ''}
      ${[1, 2, 3].map((level) => `
        <div class="field">
          <label for="category-level-${level}">${['一级', '二级', '三级'][level - 1]}分类</label>
          <select class="select" id="category-level-${level}"></select>
        </div>
      `).join('')}
      <div class="field-help" data-category-label aria-live="polite"></div>
      ${filter ? '<button type="button" class="btn btn-primary" data-category-apply>应用筛选</button>' : ''}
    </fieldset>`;
}

function options(list, placeholder, label = (category) => category.name) {
  return [
    `<option value="">${placeholder}</option>`,
    ...list.map((category) => `<option value="${esc(category.id)}">${esc(label(category))}</option>`),
  ].join('');
}

export function bindCategoryPicker(container, { initialId, filter = false, onChange, onApply }) {
  const picker = container.querySelector('[data-category-picker]');
  const accepted = picker.querySelector('[name=categoryId]');
  const query = picker.querySelector('#category-query');
  const results = picker.querySelector('#category-results');
  const label = picker.querySelector('[data-category-label]');
  const levels = [1, 2, 3].map((level) => picker.querySelector(`#category-level-${level}`));
  const selected = categoryPath(initialId).map(({ id }) => id);

  function syncSelection() {
    levels.forEach((select, index) => {
      const parent = selected[index - 1];
      const choices = index === 0 || parent ? categoryChildren(parent) : [];
      const previous = categoryById(parent);
      const canStop = filter || previous?.selectable;
      let placeholder = index === 0 && filter ? '全部分类' : '请选择';
      if (index > 0 && !parent) {
        placeholder = index === 1 ? '请先选一级分类' : '请先选二级分类';
      } else if (index > 0 && !choices.length) {
        placeholder = '该品类没有下一级';
      } else if (index > 0 && canStop) {
        placeholder = '保留上一级';
      }
      select.innerHTML = options(choices, placeholder);
      select.value = selected[index] || '';
      select.disabled = !choices.length;
    });
    const category = categoryById(selected.at(-1));
    accepted.value = filter || category?.selectable ? (category?.id ?? '') : '';
    label.textContent = category
      ? categoryLabel(category.id) + (accepted.value ? '' : ' · 请继续选择下一级')
      : (filter ? '全部分类' : '请选择品类');
  }

  function clearSearch() {
    query.value = '';
    results.parentElement.hidden = true;
  }

  levels.forEach((select, index) => {
    select.addEventListener('change', () => {
      selected.splice(index);
      if (select.value) selected.push(select.value);
      if (filter) clearSearch();
      syncSelection();
      onChange?.(accepted.value);
    });
  });
  syncSelection();
  if (!filter) return;

  query.addEventListener('input', () => {
    const term = query.value.trim();
    results.parentElement.hidden = !term;
    const matches = term ? searchCategories(term, { selectableOnly: false }) : [];
    results.innerHTML = options(matches, matches.length ? '请选择匹配品类' : '未找到匹配品类',
      (category) => categoryLabel(category.id));
  });
  results.addEventListener('change', () => {
    if (!results.value) return;
    selected.splice(0, selected.length, ...categoryPath(results.value).map(({ id }) => id));
    clearSearch();
    syncSelection();
  });
  picker.querySelector('[data-category-apply]')?.addEventListener('click', () => onApply(accepted.value || 'all'));
}
