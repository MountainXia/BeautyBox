export async function applyWebRecentLook(edit) {
  await edit('js/views/homeView.js', [
    ['  if (isCompletelyEmpty) {', `  const latestLook = summary.recentLooks[0];
  const coverUrl = latestLook?.coverAssetId ? store.getAssetUrl(latestLook.coverAssetId) : null;
  const lookShortcut = latestLook ? \`
    <button type="button" class="card row" style="width:100%;text-align:left;cursor:pointer;gap:12px;"
      data-home-recent-look data-home-look="\${esc(latestLook.id)}">
      \${coverUrl ? \`<img src="\${esc(coverUrl)}" alt="" width="56" height="56"
        style="object-fit:cover;flex-shrink:0;border-radius:8px;" />\` : ''}
      <span style="min-width:0;overflow-wrap:anywhere;">
        <strong>找回上次的妆</strong>
        <span class="muted-note" style="display:block;">\${esc(latestLook.name)} · \${esc(latestLook.lookDate)}</span>
      </span>
    </button>\` : \`
    <div class="card">
      <h2 class="section-title" style="margin-bottom:8px;">找回上次的妆</h2>
      <button type="button" class="btn btn-primary btn-sm" data-home-save-look-photo>先存一张妆照</button>
    </div>\`;

  if (isCompletelyEmpty) {`],
    ['      <div class="stack">\n        <div class="card">', '      <div class="stack">\n        ${lookShortcut}\n        <div class="card">'],
    ['    <div class="stack" style="padding-bottom:68px;">', '    <div class="stack" style="padding-bottom:68px;">\n      ${lookShortcut}'],
    ["  container.querySelectorAll('[data-home-add-look]')", `  container.querySelector('[data-home-save-look-photo]')?.addEventListener('click', () => {
    actions.openNewLook({ photoOnly: true });
  });
  container.querySelectorAll('[data-home-add-look]')`],
    ["actions.goTab('looks', { selectedLookId: el.dataset.homeLook });", "actions.goTab('looks', { selectedLookId: el.dataset.homeLook, showTrash: false });"],
  ]);

  await edit('js/app.js', [
    ["  openNewLook: () => {\n    openLookFormSheet({", "  openNewLook: ({ photoOnly = false } = {}) => {\n    openLookFormSheet({\n      photoOnly,"],
  ]);

  await edit('js/views/looksView.js', [
    ['lookId = null, repeatFrom = null, onSaved })', 'lookId = null, repeatFrom = null, photoOnly = false, onSaved })'],
    [/  const bodyHtml = `\n    <form id="look-form"/, `  const photoFields = \`
      <div class="field" data-look-photo-editor>
        \${renderPhotoPicker('look', { multiple: !photoOnly })}
        <div class="stack-sm" data-look-photo-list></div>
        \${photoOnly ? '' : renderSamplePickerGrid('')}
      </div>\`;
  const quickPhotoFields = \`
    \${photoFields}
    <label class="field">给这套妆起个名字（选填）
      <input class="input" name="name" placeholder="例如：周一通勤妆" />
    </label>
    <input type="hidden" name="lookDate" value="\${esc(todayStr())}" />
    <button type="submit" class="btn btn-primary btn-block">保存妆照</button>\`;
  const bodyHtml = \`
    <form id="look-form"`],
    ['      <div id="look-form-error" class="form-banner-error" style="display:none;"></div>', '      <div id="look-form-error" class="form-banner-error" style="display:none;"></div>\n      ${photoOnly ? quickPhotoFields : `'],
    [/      <div class="field" data-look-photo-editor>\n        <label>妆容照片<\/label>[\s\S]*?(?=      <div class="field">\n        <label>这次用到了哪些产品？)/,
      '      <label>妆容照片</label>\n      ${photoFields}\n\n'],
    ["${existing ? '保存修改' : '保存妆容记录'}</button>\n    </form>", "${existing ? '保存修改' : '保存妆容记录'}</button>\n      `}\n    </form>"],
    ["title: source ? '复刻这套妆' : existing ? '编辑妆容记录' : '新增妆容记录'", "title: photoOnly ? '先存一张妆照' : source ? '复刻这套妆' : existing ? '编辑妆容记录' : '新增妆容记录'"],
    ['          const assetIds = await photoEditor.saveAssets(createdAssets);', `          const assetIds = await photoEditor.saveAssets(createdAssets);
          if (photoOnly && !assetIds.length) {
            showFormError(errBox, '请先选一张妆照。', toast);
            return;
          }`],
    ["            name: fd.get('name'),", "            name: photoOnly ? (String(fd.get('name') || '').trim() || '我的妆照') : fd.get('name'),"],
  ]);
}
