import { categories } from './category-data.js';

export { categories };

const byId = new Map(categories.map((category) => [category.id, category]));
const byCode = new Map(categories.map((category) => [category.code, category]));

export const categoryById = (id) => byId.get(id);
export const categoryChildren = (parentId = null) => categories.filter((category) => category.parentId === parentId);

// Suggested package contents, independent of how inventory units are counted.
const specificationGroups = {
  ml: [
    'L3_MK_BASE_FOUNDATION', 'L3_MK_BASE_PRIMER', 'L3_MK_CONCEALER_LIQUID', 'L3_MK_SETTING_SPRAY',
    'L3_SK_CL_WATER', 'L3_SK_TN_TONER', 'L3_SK_TN_ESSENCE_WATER', 'L3_SK_TN_MIST',
    'L3_SK_SR_ESSENCE', 'L3_SK_SR_AMPOULE', 'L3_SK_SR_OIL', 'L3_SK_EC_LOTION',
    'L2_FR_PERFUME', 'L2_FR_MIST', 'L3_FR_PF_SPRAY', 'L3_FR_PF_ROLL', 'L3_BD_LT_OIL',
    'L3_NL_PL_REGULAR', 'L3_NL_PL_GEL', 'L3_NL_PL_BASE_TOP',
  ],
  g: [
    'L3_MK_BASE_CREAM', 'L3_MK_BASE_CUSHION', 'L3_MK_CONCEALER_CREAM',
    'L3_MK_SETTING_LOOSE', 'L3_MK_SETTING_PRESSED', 'L3_MK_LIP_STICK',
    'L3_MK_LIP_TINTED_BALM', 'L3_MK_EYE_PALETTE', 'L3_MK_BLUSH_POWDER',
    'L3_MK_CONTOUR_POWDER', 'L3_MK_HL_POWDER', 'L3_MK_OT_FACE_PALETTE', 'L2_FR_SOLID',
    'L3_SK_EC_CREAM', 'L3_SK_MK_WASH', 'L3_SK_MK_SLEEP', 'L3_BD_CR_HAND',
    'L3_BD_CR_FOOT', 'L3_BD_CR_NECK', 'L3_HR_ST_WAX',
  ],
  片: ['L3_SK_MK_SHEET', 'L3_SK_EY_PATCH', 'L2_LN_COSMETIC', 'L3_NL_TL_TIPS', 'L3_TL_OT_BLOTTING'],
};

const specificationSuggestions = new Map(Object.entries(specificationGroups)
  .flatMap(([unit, codes]) => codes.map((code) => [code, unit])));

export function suggestedSpecificationUnit(categoryId) {
  return specificationSuggestions.get(categoryById(categoryId)?.code) ?? '';
}

export function categoryPath(id) {
  const path = [];
  for (let category = categoryById(id); category; category = categoryById(category.parentId)) {
    path.unshift(category);
  }
  return path;
}

export function categoryLabel(id) {
  return categoryPath(id).map(({ name }) => name).join(' › ');
}

export function matchesCategory(id, filterId) {
  return filterId === 'all' || categoryPath(id).some((category) => category.id === filterId);
}

export function searchCategories(query, { selectableOnly = true } = {}) {
  const terms = query.toLowerCase().trim().split(/\s+/).filter(Boolean);
  return categories.filter((category) => {
    if (selectableOnly && !category.selectable) return false;
    const text = [categoryLabel(category.id), category.code, category.definition, category.examples].join(' ').toLowerCase();
    return terms.every((term) => text.includes(term));
  });
}

const directLegacy = new Map(Object.entries({
  'sub-foundation': 'L3_MK_BASE_FOUNDATION',
  'sub-cream-found': 'L3_MK_BASE_CREAM',
  'sub-cushion': 'L3_MK_BASE_CUSHION',
  'sub-primer': 'L3_MK_BASE_PRIMER',
  'sub-sunbase': 'L3_MK_BASE_SUNBASE',
  'sub-loose-powder': 'L3_MK_SETTING_LOOSE',
  'sub-pressed-powder': 'L3_MK_SETTING_PRESSED',
  'sub-lipstick': 'L3_MK_LIP_STICK',
  'sub-lipgloss': 'L3_MK_LIP_GLOSS',
  'sub-lipliner': 'L3_MK_LIP_LINER',
  'sub-eyeliner': 'L3_MK_EYE_LINER',
  'sub-mascara': 'L3_MK_EYE_MASCARA',
  'sub-lashes': 'L3_MK_EYE_LASHES',
  'sub-contourpowder': 'L3_MK_CONTOUR_POWDER',
  'sub-browpencil': 'L3_MK_BROW_PENCIL',
  'sub-browpowder': 'L3_MK_BROW_POWDER',
  'sub-browgel': 'L3_MK_BROW_GEL',
}));

function mappedLegacyCode(product) {
  const sub = String(product.subCategoryId ?? '').replace(/^c1-/, '');
  const text = [product.name, product.texture].join(' ');
  switch (sub) {
    case 'sub-concealer':
      if (/盘|膏/.test(text)) return 'L3_MK_CONCEALER_CREAM';
      return /笔|棒/.test(text) ? 'L3_MK_CONCEALER_PENCIL' : 'L3_MK_CONCEALER_LIQUID';
    case 'sub-lipglaze':
      return text.includes('唇泥') ? 'L3_MK_LIP_MUD' : 'L3_MK_LIP_GLAZE';
    case 'sub-lipbalm':
      return String(product.shade ?? '').trim() || /变色|润色|有色/.test(text)
        ? 'L3_MK_LIP_TINTED_BALM' : 'L3_SK_OT_LIPBALM';
    case 'sub-eyeshadow':
      return /液体|眼影蜜|眼影笔/.test(text) ? 'L3_MK_EYE_LIQUID' : 'L3_MK_EYE_PALETTE';
    case 'sub-blush':
      return /膏|液体|慕斯/.test(text) ? 'L3_MK_BLUSH_CREAM' : 'L3_MK_BLUSH_POWDER';
    case 'sub-contour':
      return /棒|液/.test(text) ? 'L3_MK_CONTOUR_STICK' : 'L3_MK_CONTOUR_POWDER';
    case 'sub-highlighter':
      return /高光液|棒|膏/.test(text) ? 'L3_MK_HL_LIQUID' : 'L3_MK_HL_POWDER';
    case 'sub-serum':
      if (/安瓶|次抛/.test(text)) return 'L3_SK_SR_AMPOULE';
      return /精华油|美容油/.test(text) ? 'L3_SK_SR_OIL' : 'L3_SK_SR_ESSENCE';
    case 'sub-cream':
      return /乳/.test(text) && !/霜/.test(text) ? 'L3_SK_EC_LOTION' : 'L3_SK_EC_CREAM';
    case 'sub-sunscreen':
      if (/身体/.test(text)) return 'L2_BD_SUNSCREEN';
      return /喷雾|棒/.test(text) ? 'L3_SK_SS_SPRAY_STICK' : 'L3_SK_SS_LOTION';
    case 'sub-toner':
      if (/精华水|神仙水/.test(text)) return 'L3_SK_TN_ESSENCE_WATER';
      return /喷雾/.test(text) ? 'L3_SK_TN_MIST' : 'L3_SK_TN_TONER';
    default:
      return directLegacy.get(sub);
  }
}

const legacyMakeup = new Set(['cat-base', 'cat-lip', 'cat-eye', 'cat-cheek', 'cat-contour', 'cat-brow']);

export function migrateProductCategory(product) {
  if (categoryById(product.categoryId)?.selectable) return;
  const oldId = String(product.categoryId ?? '').replace(/^c1-/, '');
  const fallback = oldId === 'cat-care' ? 'L2_SK_OTHER'
    : legacyMakeup.has(oldId) ? 'L2_MK_OTHER' : 'L3_OT_UNCLASSIFIED';
  const code = mappedLegacyCode(product);
  const resolved = byCode.get(code);
  const category = resolved ?? byCode.get(fallback);
  if (!resolved) {
    product.legacyCategory = { categoryId: product.categoryId ?? '', subCategoryId: product.subCategoryId ?? '' };
    product.categoryNeedsReview = true;
  }
  product.categoryId = category.id;
  product.subCategoryId = '';
  product.quantityUnit ||= category.defaultUnit;
}
