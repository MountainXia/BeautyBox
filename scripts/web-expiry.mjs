export async function applyWebExpiry(edit) {
  await edit('js/expiry.js', [
    [' * A3. 两种推算结果同时存在且不一致时，系统不自动取舍，标记为“待确认”，由用户填写确认值。', ' * 网页 V3.1：使用中且两个日期都可计算时，取较早的日期。'],
    ['export function computeExpiryCandidates(item) {', `function packagingExpiryCandidate(item) {
  if (!isValidDate(item.packagingExpDate)) return null;
  return {
    basis: 'packaging_exp',
    label: '包装标注到期日',
    date: item.packagingExpDate,
    formula: '包装标注到期日',
    missingHint: null,
  };
}

export function computeExpiryCandidates(item) {`],
    ['  const out = [];\n  if (isValidDate(item.manufactureDate)', `  const out = [];
  const packaging = packagingExpiryCandidate(item);
  if (packaging) {
    out.push(packaging);
  } else if (isValidDate(item.manufactureDate)`],
    ['  if (hasMfg && !hasShelf) hints.push', '  const hasPackaging = isValidDate(item.packagingExpDate);\n  if (!hasPackaging && hasMfg && !hasShelf) hints.push'],
    ['  if (!hasMfg && hasShelf) hints.push', '  if (!hasPackaging && !hasMfg && hasShelf) hints.push'],
    [' * - 未开封推算：生产日期 + 未开封保质期（月）', ' * - 未开封到期日：优先使用包装标注到期日，否则用生产日期 + 未开封保质期（月）'],
    ['    unopened: hasMfg && hasShelf', '    unopened: packagingExpiryCandidate(item) ?? (hasMfg && hasShelf'],
    ['          missingHint: unopenedMissing,\n        },', '          missingHint: unopenedMissing,\n        }),'],
    [/\/\*\* 对应数据库 computed_expiry_date[\s\S]*?(?=\/\*\*\n \* 有效期状态)/, `/** 只采用符合当前使用状态、且有实际输入依据的日期。 */
export function recommendExpiry(dual, status) {
  const candidates = [];
  if (status === 'unopened') {
    if (dual.unopened.date) candidates.push(dual.unopened);
  } else if (status === 'in_use' || status === 'used_up' || status === 'idle') {
    if (dual.unopened.date) candidates.push(dual.unopened);
    if (dual.opened.date) candidates.push(dual.opened);
    candidates.sort((a, b) => a.date.localeCompare(b.date));
  }
  return {
    date: candidates[0]?.date ?? null,
    basis: candidates.length === 2 ? 'earlier' : (candidates[0]?.basis ?? 'none'),
    candidates,
  };
}

export function recommendExpiryForForm(dual, status) {
  const hasUnrecordedStatus = status === '' || status === 'unrecorded';
  return recommendExpiry(dual, hasUnrecordedStatus ? 'unopened' : status);
}

export function deriveComputedExpiry(item) {
  const dual = deriveDualComputedExpiry(item);
  const recommendation = recommendExpiry(dual, item.status);
  return {
    computedExpiryDate: recommendation.date,
    expiryBasis: recommendation.basis,
    unopenedComputedExpiry: dual.unopened.date,
    openedComputedExpiry: dual.opened.date,
  };
}

export function resolveExpiry(item) {
  return {
    ...resolveItemExpiryForDisplay(item),
    needsReconfirm: Boolean(item?.confirmedExpiryDate && item.expiryNeedsReconfirm),
  };
}

`],
    [/\/\*\*\n \* 按使用状态解析[\s\S]*?(?=\/\*\*\n \* 计算从开封日期)/, `/** 手动确认的日期优先用于显示。 */
export function resolveItemExpiryForDisplay(item) {
  if (isValidDate(item?.confirmedExpiryDate)) {
    return { source: 'confirmed', date: item.confirmedExpiryDate, candidates: [] };
  }
  const recommendation = recommendExpiry(deriveDualComputedExpiry(item || {}), item?.status);
  return { source: recommendation.date ? 'computed' : 'none', ...recommendation };
}

`],
  ]);

  await edit('js/store.js', [
    [/      if \(item\.unopenedComputedExpiry === undefined[\s\S]*?(?=      if \(item\.usedUpDate)/,
      '      Object.assign(item, deriveComputedExpiry(item));\n'],
    ['    const draftDates = {\n      manufactureDate:', '    const draftDates = {\n      status,\n      manufactureDate:'],
  ]);

  await edit('js/views/boxView.js', [
    ['  resolveItemExpiryForDisplay,', '  recommendExpiry,\n  recommendExpiryForForm,\n  resolveItemExpiryForDisplay,'],
    [/          <button[^\n]+data-adopt-unopened[^\n]+\n[^\n]+data-adopt-opened[^\n]+/, '          <button type="button" class="btn btn-soft btn-sm" data-adopt-expiry>使用建议到期日</button>'],
    [/  const btnUnopened[^\n]+\n  const btnOpened[^\n]+/, "  const adoptExpiry = box.querySelector('[data-adopt-expiry]');"],
    ["    if (previewEl) {\n      const lines = [", `    const recommendation = openedBeforeMfg ? null : recommendExpiryForForm(dual, curStatus).date;
    if (previewEl) {
      const lines = [
        recommendation ? \`建议到期日：\${recommendation}\` : '暂时无法计算到期日',`],
    [/    if \(btnUnopened\) \{[\s\S]*?    return dual;\n  };(?=\n\n  \[mfgInput)/, `    adoptExpiry.hidden = !recommendation;
    adoptExpiry.style.display = recommendation ? '' : 'none';
    adoptExpiry.textContent = recommendation ? \`使用建议到期日 \${recommendation}\` : '使用建议到期日';
    return recommendation;
  };`],
    [/  btnUnopened\?\.addEventListener[\s\S]*?(?=  refresh\(\);\n})/, `  adoptExpiry.addEventListener('click', () => {
    const recommendation = refresh();
    if (recommendation && confInput) {
      confInput.value = recommendation;
      draft.confirmedExpiryDate = recommendation;
    }
  });

`],
    [/        if \(previewEl\) \{\n          previewEl\.textContent = openedBeforeMfg[\s\S]*?(?=        if \(clearBtn\))/, `        const recommendation = openedBeforeMfg ? null : recommendExpiry(dual, 'in_use').date;
        if (previewEl) {
          previewEl.textContent = openedBeforeMfg
            ? \`开封日期（\${openedVal}）不能早于生产日期（\${item.manufactureDate}）。\`
            : recommendation ? \`建议到期日：\${recommendation}\` : '暂时无法计算到期日。';
        }
        if (adoptBtn) {
          adoptBtn.disabled = !recommendation;
          adoptBtn.style.display = recommendation ? '' : 'none';
          adoptBtn.textContent = recommendation ? \`使用建议到期日 \${recommendation}\` : '使用建议到期日';
        }
`],
    [/        return dual;(?=\n      };\n\n      \[openedInp)/, '        return recommendation;'],
    ['        const dual = refresh();\n        if (dual.opened.date && confInp) {\n          confInp.value = dual.opened.date;', '        const recommendation = refresh();\n        if (recommendation && confInp) {\n          confInp.value = recommendation;'],
    [/重新按照生产日期和未开封保质期计算到期日/g, '按未开封规则重新计算到期日'],
    ["未填写生产日期与未开封保质期", "可填写包装标注到期日，或填写生产日期和未开封保质期"],
    ['未开封与开封后分别独立推算、互不覆盖，也不会自动取较早日期。', '开封后如果两个日期都能算出来，会建议较早的日期。你确认过的日期会保留。'],
  ]);
}
