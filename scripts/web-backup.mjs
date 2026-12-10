export async function applyWebBackup(edit) {
  await edit('js/store.js', [
    [/^/, "import { assertBackupGeneration, readBackupPointer } from '../backup-storage.js';\n"],
    ['    this.state = this.loadState();', `    this.backupStateKey = readBackupPointer(this.storage, STORAGE_KEY).stateKey;
    this.state = this.loadState();`],
    ['        const raw = this.storage.getItem(STORAGE_KEY);', '        const raw = this.storage.getItem(this.backupStateKey);'],
    ['      this.storage.setItem(STORAGE_KEY, JSON.stringify(state));', `      assertBackupGeneration(this.storage, STORAGE_KEY, this.backupStateKey);
      this.storage.setItem(this.backupStateKey, JSON.stringify(state));`],
  ]);
  await edit('js/views/meView.js', [
    ['import { getMediaBlob }', "import { bindWebBackup } from '../../backup-ui.js';\nimport { STORAGE_KEY } from '../store.js';\nimport { getMediaBlob, saveMediaBlob, deleteMediaBlob }"],
    ['<div>JSON 和 CSV 导出记录，照片单独导出。备份恢复仍在开发。</div>', '<div>完整备份包含记录、照片和设置，可能含私人资料。请保存在你信任的位置。</div>'],
    ['            <a id="me-archive-link" hidden>下载 ZIP</a>', `            <a id="me-archive-link" hidden>下载 ZIP</a>
            <button type="button" class="btn btn-soft btn-block" data-web-backup-create>生成完整备份</button>
            <a class="btn btn-secondary btn-block" data-web-backup-download hidden style="display:none;">下载完整备份</a>
            <label class="field">从完整备份恢复
              <input class="input" type="file" data-web-backup-file />
            </label>
            <button type="button" class="btn btn-secondary btn-block" data-web-backup-revert hidden>恢复上一次保留的资料</button>
            <p class="muted-note" role="status" aria-live="polite" data-web-backup-status></p>`],
    ['  bindDataExports(container, { store, readBlob: getMediaBlob, toast });', `  bindDataExports(container, { store, readBlob: getMediaBlob, toast });
  bindWebBackup(container, { store, baseKey: STORAGE_KEY, readPhoto: getMediaBlob,
    writePhoto: saveMediaBlob, removePhoto: deleteMediaBlob, dialog, toast });`],
  ]);
  await edit('js/app.js', [
    [/^/, "import { backupPointerKey } from '../backup-storage.js';\nimport { STORAGE_KEY } from './store.js';\n"],
    ['const toast = createToastManager(document.getElementById(\'toast-root\'));', `const toast = createToastManager(document.getElementById('toast-root'));
window.addEventListener('storage', (event) => {
  if (event.key === backupPointerKey(STORAGE_KEY)) toast('另一个页面已切换资料，请刷新后继续使用。');
});`],
    ['备份恢复功能仍在开发。', '完整备份可以在「我的」生成或恢复。'],
  ]);
}
