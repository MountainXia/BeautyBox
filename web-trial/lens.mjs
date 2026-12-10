import { categoryById } from './taxonomy.js';

export const lensCycles = Object.freeze({
  daily: { label: '日抛', days: 0 },
  biweekly: { label: '双周抛', days: 14 },
  monthly: { label: '月抛', days: 30 },
  quarterly: { label: '季抛', days: 90 },
  semiannual: { label: '半年抛', days: 180 },
  annual: { label: '年抛', days: 365 },
  other: { label: '其他', days: null },
});

export const lensEyeSides = Object.freeze({
  unspecified: '未指定', left: '左眼', right: '右眼', both: '双眼通用',
});

export const isLensCategory = (id) => categoryById(id)?.specialtyGroup === 'lens';

export function lensDates(item, product) {
  if (!isLensCategory(product?.categoryId)) return item;
  return {
    ...item,
    isLensBox: true,
    replacementCycle: product.replacementCycle || null,
    lensSinglePiece: product.specificationUnit === '片' && Number(product.specificationValue) === 1,
  };
}

export function lensExpiryCandidates(item, { isValidDate, addDays, addMonths, isPositiveIntMonths }) {
  const packageDate = isValidDate(item.packagingExpDate) ? item.packagingExpDate : null;
  const hasOpened = isValidDate(item.openedDate);
  const cycle = lensCycles[item.replacementCycle];
  const opened = hasOpened && cycle?.days != null ? addDays(item.openedDate, cycle.days)
    : hasOpened && isPositiveIntMonths(item.paoMonths) ? addMonths(item.openedDate, item.paoMonths) : null;
  const dailyBox = item.replacementCycle === 'daily' && !item.lensSinglePiece;
  return {
    unopened: {
      basis: 'packaging_exp',
      label: '包装到期日',
      date: packageDate,
      formula: '外包装印刷日期',
      missingHint: packageDate ? null : '请填写外包装印刷的到期日',
    },
    opened: {
      basis: 'lens_open_cycle',
      label: '开封后更换',
      date: dailyBox ? null : opened,
      formula: cycle?.days != null ? `${item.openedDate} + ${cycle.days} 天`
        : `${item.openedDate} + ${item.paoMonths} 个月`,
      missingHint: dailyBox && hasOpened
        ? `已拆开的日抛镜片于 ${item.openedDate} 当天使用，未拆封的镜片仍看包装到期日`
        : opened ? null : '请补充开封日期和更换周期，或填写开封后使用期限',
    },
  };
}
