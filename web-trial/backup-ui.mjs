import { buildWebBackup, readWebBackup } from './backup-file.js';
import { assertBackupGeneration, readBackupPointer, readSafetyPoint, restoreWebBackup } from './backup-storage.js';

let downloadURL;

export function bindWebBackup(container, { store, baseKey, readPhoto, writePhoto, removePhoto, dialog, toast }) {
  const create = container.querySelector('[data-web-backup-create]');
  if (!create) return;
  const input = container.querySelector('[data-web-backup-file]');
  const previous = container.querySelector('[data-web-backup-revert]');
  const output = container.querySelector('[data-web-backup-download]');
  const status = container.querySelector('[data-web-backup-status]');
  previous.hidden = !readBackupPointer(store.storage, baseKey).checkpointId;
  previous.style.display = previous.hidden ? 'none' : '';
  let busy = false;

  const run = async (message, work) => {
    if (busy) return;
    busy = true;
    for (const control of [create, input, previous]) control.disabled = true;
    status.textContent = message;
    try {
      await work();
    } catch (error) {
      status.textContent = error instanceof SyntaxError ? '备份文件格式无法读取。' : error.message || '处理备份失败。';
      toast(status.textContent);
    } finally {
      busy = false;
      for (const control of [create, input, previous]) control.disabled = false;
    }
  };

  create.addEventListener('click', () => run('正在读取资料并校验照片…', async () => {
    output.hidden = true;
    output.style.display = 'none';
    output.removeAttribute('href');
    if (downloadURL) URL.revokeObjectURL(downloadURL);
    downloadURL = undefined;
    assertBackupGeneration(store.storage, baseKey, store.backupStateKey);
    const snapshot = store.normalizeState(JSON.parse(store.storage.getItem(store.backupStateKey)));
    const backup = await buildWebBackup(snapshot, readPhoto);
    if (!output.isConnected) return;
    downloadURL = URL.createObjectURL(backup);
    output.href = downloadURL;
    output.download = '妆匣完整备份-' + new Date().toISOString().slice(0, 10) + '.beautybox-web';
    output.hidden = false;
    output.style.display = '';
    status.textContent = '完整备份已生成，请下载并保存在「文件」中。';
  }));

  const confirmRestore = async (backup, checkpointId) => {
    const date = backup.createdAt.slice(0, 10);
    status.textContent = '备份校验通过，等待确认。';
    const confirmed = await dialog.confirm({
      title: checkpointId ? '打开上一次恢复前的资料？' : '从这份备份恢复？',
      message: `备份日期 ${date}，含 ${backup.state.products.length} 款产品、${backup.state.looks.length} 篇妆容、${backup.photos.size} 张照片。确认后会切换资料，妆匣会先保留你现在的资料。`,
      confirmLabel: '确认恢复',
      cancelLabel: '取消',
    });
    if (!confirmed) {
      status.textContent = '已取消恢复。';
      return;
    }
    status.textContent = '正在保留当前资料并准备恢复，请保持网页打开…';
    await restoreWebBackup({
      backup, store, baseKey, readPhoto, writePhoto, removePhoto,
      restoreExistingCheckpoint: checkpointId,
    });
    status.textContent = '恢复完成，正在重新打开妆匣…';
    location.reload();
  };

  input.addEventListener('change', () => {
    const file = input.files?.[0];
    input.value = '';
    if (file) void run('正在校验备份文件…', async () => confirmRestore(await readWebBackup(file)));
  });
  previous.addEventListener('click', () => run('正在检查恢复安全点…', async () => {
    const { backup, checkpointId } = await readSafetyPoint(store.storage, baseKey);
    await confirmRestore(backup, checkpointId);
  }));
}
