export async function applyWebLookRatings(edit) {
  await edit('js/shareCard.js', [
    ['export const SHARE_CARD_LABELS', `export const lookRatings = [
  ['selfRating', '整体满意度'],
  ['coordinationRating', '妆容协调度'],
  ['colorRating', '色彩表现'],
  ['wearRating', '持妆表现'],
];

export function filledLookRatings(look) {
  return lookRatings.filter(([key]) => Number.isInteger(look?.[key]) && look[key] >= 1 && look[key] <= 5);
}

export const SHARE_CARD_LABELS`],
    [`  if (opts.showRating && look?.selfRating) {
    chips.push({ text: renderStars(look.selfRating), tone: 'sage' });
  }`, `  if (opts.showRating) {
    for (const [key, label] of filledLookRatings(look)) {
      chips.push({ text: label + ' ' + renderStars(look[key]), tone: 'sage' });
    }
  }`],
  ]);
  await edit('js/views/looksView.js', [
    ['import { buildShareCardPayload, renderShareCardToPng }',
      'import { buildShareCardPayload, filledLookRatings, lookRatings, renderShareCardToPng }'],
    ['          <span class="pill pill-accent">${renderStars(look.selfRating)}</span>\n', ''],
    [/<div>整体协调[^\n]+\n[^\n]+色彩搭配[^\n]+\n[^\n]+持妆表现[^\n]+/, `${'${'}filledLookRatings(look)
            .map(([key, label]) => \`<div>\${label}：\${renderStars(look[key])}</div>\`).join('')}`],
    [/<label>综合自评（1–5 星）<\/label>[\s\S]*?<\/select>/, `${'${'}lookRatings.map(([key, label]) => \`
          <label for="look-rating-\${key}">\${label}（选填）</label>
          <select class="select" id="look-rating-\${key}" name="\${key}">
            <option value="">不评分</option>
            \${[5, 4, 3, 2, 1].map((rating) =>
              \`<option value="\${rating}" \${existing?.[key] === rating ? 'selected' : ''}>\${rating} 星</option>\`
            ).join('')}
          </select>
        \`).join('')}`],
    [/            selfRating: fd.get\('selfRating'\),[\s\S]*?wearRating: fd.get\('selfRating'\),/,
      "            ...Object.fromEntries(lookRatings.map(([key]) => [key, fd.get(key)])),"],
    [": 'sample-look-commute';", ": (existing ? '' : 'sample-look-commute');"],
    ['            selectedItems: checkedItems,', `            selectedItems: checkedItems,
            preservePhotos: Boolean(existing && (assetIds[0] ?? null) === (existing.coverAssetId ?? null)),
            preserveProducts: Boolean(existing && heldItems.every((item) =>
              existingItemIds.has(item.id) === checkedItems.includes(item.id))),`],
    ['${shareOpts.showRating ? `<span class="pill pill-sage">${renderStars(look.selfRating)}</span>` : \'\'}',
      `${'${'}shareOpts.showRating ? filledLookRatings(look)
            .map(([key, label]) => \`<span class="pill pill-sage">\${label} \${renderStars(look[key])}</span>\`).join('') : ''}`],
    ['data-share-opt="showRating" checked /> 星级', 'data-share-opt="showRating" checked /> 妆容评分'],
  ]);

  await edit('js/views/homeView.js', [
    ['<div style="font-size:11px;color:var(--accent);margin-top:3px;">${renderStars(look.selfRating)}</div>',
      "${look.selfRating == null ? '' : `<div style=\"font-size:11px;color:var(--accent);margin-top:3px;\">${renderStars(look.selfRating)}</div>`}"],
  ]);

  await edit('js/store.js', [
    ['  saveLook(input) {\n', `  saveLook(input) {
    const optionalScore = (raw) => {
      const score = Number(raw);
      return Number.isInteger(score) && score >= 1 && score <= 5 ? score : null;
    };
`],
    [/        selfRating: Number\(input.selfRating\) \|\| 5,[\s\S]*?wearRating: Number\(input.wearRating\) \|\| 5,/, `        selfRating: optionalScore(input.selfRating),
        coordinationRating: optionalScore(input.coordinationRating),
        colorRating: optionalScore(input.colorRating),
        wearRating: optionalScore(input.wearRating),`],
    ["      const lookId = input.id || uid('look');", `      const lookId = input.id || uid('look');
      const replacePhotos = !input.id || !input.preservePhotos;
      const replaceProducts = !input.id || !input.preserveProducts;`],
    [`        this.state.lookPhotos = this.state.lookPhotos.filter((lp) => lp.lookId !== lookId);
        this.state.lookProductItems = this.state.lookProductItems.filter((lpi) => lpi.lookId !== lookId);`,
      `        if (replacePhotos) this.state.lookPhotos = this.state.lookPhotos.filter((lp) => lp.lookId !== lookId);
        if (replaceProducts) this.state.lookProductItems = this.state.lookProductItems.filter((lpi) => lpi.lookId !== lookId);`],
    ['      assetIds.forEach((aid, idx) => {', '      (replacePhotos ? assetIds : []).forEach((aid, idx) => {'],
    ['      const selectedItems = Array.isArray(input.selectedItems) ? input.selectedItems : [];',
      '      const selectedItems = replaceProducts && Array.isArray(input.selectedItems) ? input.selectedItems : [];'],
  ]);
}
