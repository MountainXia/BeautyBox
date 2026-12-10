import { execFile } from 'node:child_process';
import { cp, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { promisify } from 'node:util';

const run = promisify(execFile);

export async function addWebTaxonomy({ repo, output, edit }) {
  const exportSeed = `
import json, pathlib, sqlite3, sys
root = pathlib.Path(sys.argv[1])
db = sqlite3.connect(":memory:")
db.row_factory = sqlite3.Row
db.execute("PRAGMA foreign_keys = ON")
db.executescript((root / "database/migrations/0001_schema_v1.sql").read_text(encoding="utf-8"))
db.executescript((root / "database/seeds/0001_categories_v1.sql").read_text(encoding="utf-8"))
rows = db.execute("""
  SELECT id, code, parent_id AS parentId, level, name, default_unit AS defaultUnit,
         allow_direct_product AS selectable, sort_order AS sortOrder, definition, examples_text AS examples, specialty_group_code AS specialtyGroup
  FROM categories WHERE is_active = 1 AND deleted_at IS NULL ORDER BY sort_order
""").fetchall()
print(json.dumps([dict(row) | {"isSystem": True, "selectable": bool(row["selectable"])}
                  for row in rows], ensure_ascii=False))
`;
  const { stdout } = await run('python3', ['-c', exportSeed, repo], { encoding: 'utf8' });
  await writeFile(path.join(output, 'category-data.js'), `export const categories = ${stdout.trim()};\n`);
  for (const module of ['taxonomy', 'category-picker']) {
    await cp(path.join(repo, 'web-trial', module + '.mjs'), path.join(output, module + '.js'));
  }

  await edit('js/store.js', [
    ['export const STORAGE_KEY', "import { categories, categoryById, categoryLabel, matchesCategory, migrateProductCategory } from '../taxonomy.js';\n\nexport const STORAGE_KEY"],
    [/    if \(!Array\.isArray\(state\.categories\)\)[\s\S]*?(?=    if \(!Array\.isArray\(state\.products\)\))/, '    state.categories = categories;\n'],
    ['    for (const prod of state.products) {', '    for (const prod of state.products) {\n      migrateProductCategory(prod);'],
    [/    categories: \[[\s\S]*?\n    \],/, '    categories,'],
    ['    state.version = 2;', '    state.version = 3;'],
    ['    version: 2,', '    version: 3,'],
    ["['ml', 'g', '瓶', '支', '盒', '把', '套', '块', '个']", "['ml', 'g', '片', '支', '枚', '瓶', '盒', '把', '套', '块', '个']"],
    ['  const list = CATEGORY_SUBCATEGORIES[categoryId] || [];', "  const category = categoryById(categoryId);\n  if (category) return { subCategoryName: '', defaultUnit: category.defaultUnit };\n  const list = CATEGORY_SUBCATEGORIES[categoryId] || [];"],
    [/!categoryId \|\| !this\.state\.categories\.some\(\(c\) => c\.id === categoryId\)/g, '!categoryById(categoryId)?.selectable'],
    [/return this\.failValidation\('product', 'categoryId', '请选择产品分类'\);/g, "return this.failValidation('product', 'categoryId', '请选择可保存的二级或三级品类');"],
    ['        existing.categoryId = categoryId;', '        if (existing.categoryId !== categoryId) delete existing.categoryNeedsReview;\n        existing.categoryId = categoryId;'],
    ['      categorySnapshot: this.getCategoryName(prod.categoryId),', '      categorySnapshot: categoryLabel(prod.categoryId),'],
    ['    const categoryStats = this.state.categories\n', '    const categoryStats = this.state.categories.filter((category) => category.level === 1)\n'],
    ['activeProducts.filter((p) => p.categoryId === cat.id)', 'activeProducts.filter((p) => matchesCategory(p.categoryId, cat.id))'],
  ]);

  await edit('js/views/boxView.js', [
    ['import { getSampleArtworkOptions }', "import { categoryById, categoryLabel, matchesCategory, suggestedSpecificationUnit } from '../../taxonomy.js';\nimport { bindCategoryPicker, renderCategoryPicker } from '../../category-picker.js';\nimport { getSampleArtworkOptions }"],
    ['  CATEGORY_SUBCATEGORIES,\n', ''],
    ["if (catFilter !== 'all' && p.categoryId !== catFilter)", 'if (!matchesCategory(p.categoryId, catFilter))'],
    ['          store.getCategoryName(p.categoryId),', '          categoryLabel(p.categoryId),'],
    [/const catName = store\.getCategoryName\(prod\.categoryId\);/g, 'const catName = categoryLabel(prod.categoryId);'],
    [/      <div class="chips-scroll" id="box-cat-scroll"[\s\S]*?\n      <\/div>/, `      <div class="row-wrap" aria-label="分类筛选">
        <button type="button" class="chip \${catFilter !== 'all' ? 'is-active' : ''}" data-box-category-picker>
          \${catFilter === 'all' ? '筛选品类' : esc(categoryLabel(catFilter))}
        </button>
        \${catFilter === 'all' ? '' : '<button type="button" class="chip" data-box-cat="all">清除品类筛选</button>'}
      </div>`],
    [/  const categories = store.state.categories;[\s\S]*?  const defaultCur/, '  const initCategoryId = existing?.categoryId;\n  const defaultCur'],
    ['  let selectedCatId = initPrimaryId;\n  let selectedSubId = initSubId;\n', ''],
    ["existing?.quantityUnit || initUnitInfo.defaultUnit || '件'", "existing?.quantityUnit || '件'"],
    ["{ value: '', unit: 'ml', customUnit: '' }", "{ value: '', unit: '', customUnit: '' }"],
    ["!['ml', 'g', '其他'].includes(rawSpecParts.unit)", "!['ml', 'g', '片', '支', '枚', '其他'].includes(rawSpecParts.unit)"],
    ["${['ml', 'g'].map", "${['ml', 'g', '片', '支', '枚'].map"],
    ["  let unitManuallyChanged", "  let specificationUnitManuallyChanged = Boolean(specParts.unit);\n  let unitManuallyChanged"],
    [/  const renderSubOptions = [\s\S]*?(?=  const bodyHtml =)/, ''],
    [/      <div class="field-row">\n        <div class="field">\n          <label>一级分类[\s\S]*?\n      <\/div>/, `      \${renderCategoryPicker()}
      \${existing?.categoryNeedsReview ? '<div class="field-help">这条记录沿用旧品类，请确认正确品类后保存。</div>' : ''}`],
    ["      const priEl = body.querySelector('#box-f-pri');\n      const subEl = body.querySelector('#box-f-sub');", "      const categoryInput = body.querySelector('[name=categoryId]');"],
    ['        const catName = store.getCategoryName(priEl.value);\n        const { subCategoryName } = findSubCategoryInfo(priEl.value, subEl.value);', "        const catName = categoryById(categoryInput.value)?.name || '';"],
    ['          subCategoryName,\n          shade: shadeEl.value,', '          shade: shadeEl.value,'],
    ["      const specUnitEl = body.querySelector", "      const specValueEl = form.elements.specificationValue;\n      const specUnitEl = body.querySelector"],
    [/      priEl.addEventListener\('change'[\s\S]*?(?=      \[brandEl, shadeEl, nameEl\])/, `      bindCategoryPicker(body, {
        initialId: initCategoryId,
        onChange: (categoryId) => {
          if (!specificationUnitManuallyChanged && (!specValueEl.value.trim() || !specUnitEl.value)) {
            specUnitEl.value = suggestedSpecificationUnit(categoryId);
          }
          if (categoryId && !unitManuallyChanged) {
            quantityUnit = categoryById(categoryId).defaultUnit || '件';
            if (qtyUnitEl) {
              qtyUnitEl.value = QUANTITY_UNITS.includes(quantityUnit) ? quantityUnit : '其他';
              qtyCustomWrap.style.display = qtyUnitEl.value === '其他' ? '' : 'none';
              qtyCustomEl.value = qtyUnitEl.value === '其他' ? quantityUnit : '';
            }
          }
          updateNamePreview();
        },
      });

`],
    ["      specUnitEl?.addEventListener('change', () => {", "      specUnitEl?.addEventListener('change', () => {\n        specificationUnitManuallyChanged = true;"],
    ['        const fd = new FormData(form);\n        const resolvedQtyUnit', `        const fd = new FormData(form);
        if (!categoryById(fd.get('categoryId'))?.selectable) {
          showFormError(errBox, '请选择可保存的二级或三级品类', toast);
          return;
        }
        const resolvedQtyUnit`],
    ["            subCategoryId: fd.get('subCategoryId'),\n", ''],
    ["            specificationUnit: fd.get('specificationUnit'),", `            specificationUnit: specificationUnitManuallyChanged || specValueEl.value.trim()
              ? fd.get('specificationUnit') : '',`],
    ["  container.querySelectorAll('[data-box-cat]')", `  container.querySelector('[data-box-category-picker]')?.addEventListener('click', () => {
    sheet.open({
      title: '按品类筛选',
      bodyHtml: renderCategoryPicker({ filter: true }),
      onMount: (body, close) => bindCategoryPicker(body, {
        filter: true,
        initialId: viewState.categoryId,
        onApply: (categoryId) => {
          close();
          viewState.categoryId = categoryId;
          actions.rerender();
        },
      }),
    });
  });

  container.querySelectorAll('[data-box-cat]')`],
  ]);
}
