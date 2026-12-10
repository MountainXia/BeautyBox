import { lensEyeSides } from './lens.js';

export function wearingEyes(item) {
  if (item?.lensEyeSide === 'left' || item?.lensEyeSide === 'right') return [item.lensEyeSide];
  return ['left', 'right'];
}

export function lensBoxLabel(product, item, allItems) {
  const ordinal = allItems.filter((entry) => entry.productId === item.productId)
    .findIndex((entry) => entry.id === item.id) + 1;
  return [product.name, '第 ' + ordinal + ' 盒', lensEyeSides[item.lensEyeSide] || '未指定',
    item.lensPower, item.batchCode ? '批号 ' + item.batchCode : ''].filter(Boolean).join(' · ');
}

export function collectLensUsage(logs) {
  const totals = new Map();
  for (const log of logs) {
    if (log.wornEye !== 'left' && log.wornEye !== 'right') continue;
    let summary = totals.get(log.productItemId);
    if (!summary) {
      summary = { count: 0, dates: new Set() };
      totals.set(log.productItemId, summary);
    }
    summary.count++;
    summary.dates.add(log.usedDate);
  }
  return totals;
}
