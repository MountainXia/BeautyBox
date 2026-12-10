import { assignRestoredPhotoIds, buildWebBackup, readWebBackup } from './backup-file.js';

export const backupPointerKey = (baseKey) => baseKey + ':backup-active';

export function readBackupPointer(storage, baseKey) {
  const raw = storage?.getItem(backupPointerKey(baseKey));
  if (!raw) return { raw: null, stateKey: baseKey, checkpointId: null, previousStateKey: null };
  const pointer = JSON.parse(raw);
  const prefix = baseKey + ':restored-';
  if (typeof pointer?.stateKey !== 'string' || !pointer.stateKey.startsWith(prefix) ||
      typeof pointer?.checkpointId !== 'string' || !pointer.checkpointId.startsWith('checkpoint-')) {
    throw new Error('无法读取恢复索引，现有资料仍保留在本机。');
  }
  return { ...pointer, raw };
}

export function assertBackupGeneration(storage, baseKey, stateKey) {
  if (readBackupPointer(storage, baseKey).stateKey !== stateKey) {
    throw new Error('另一个页面已恢复资料，请刷新后再保存。');
  }
}

let checkpointConnection;

function checkpointDb() {
  if (!checkpointConnection) {
    checkpointConnection = new Promise((resolve, reject) => {
      const request = indexedDB.open('beautybox_web_recovery_v1', 1);
      request.onupgradeneeded = () => request.result.createObjectStore('recovery');
      request.onsuccess = () => {
        const db = request.result;
        db.onversionchange = () => { db.close(); checkpointConnection = undefined; };
        resolve(db);
      };
      request.onerror = () => reject(request.error);
    }).catch((error) => {
      checkpointConnection = undefined;
      throw error;
    });
  }
  return checkpointConnection;
}

async function checkpointRequest(mode, action) {
  const db = await checkpointDb();
  return new Promise((resolve, reject) => {
    const tx = db.transaction('recovery', mode);
    const request = action(tx.objectStore('recovery'));
    tx.oncomplete = () => resolve(request.result);
    tx.onabort = () => reject(tx.error || new Error('安全点存储事务已取消。'));
  });
}

async function withCommitGate(commit) {
  const db = await checkpointDb();
  return new Promise((resolve, reject) => {
    // A readwrite transaction on this store serializes commit attempts across tabs.
    const tx = db.transaction('recovery', 'readwrite');
    tx.onabort = () => reject(tx.error || new Error('恢复提交已取消。'));
    const lockRequest = tx.objectStore('recovery').get('commit-gate');
    lockRequest.onsuccess = () => {
      try {
        // The synchronous generation switch is the final commit. The checkpoint
        // and all restored photos are already durable before entering this gate.
        resolve(commit());
      } catch (error) {
        reject(error);
      }
    };
  });
}

export const localCheckpoints = {
  put: (id, blob) => checkpointRequest('readwrite', (store) => store.put(blob, id)),
  get: (id) => checkpointRequest('readonly', (store) => store.get(id)),
  remove: (id) => checkpointRequest('readwrite', (store) => store.delete(id)),
  withCommitGate,
};

export async function restoreWebBackup({
  backup, store, baseKey, readPhoto, writePhoto, removePhoto, checkpoints = localCheckpoints,
  restoreExistingCheckpoint,
}) {
  const storage = store.storage;
  if (!storage) throw new Error('此浏览器无法写入本机资料。');
  const pointer = readBackupPointer(storage, baseKey);
  assertBackupGeneration(storage, baseKey, store.backupStateKey);
  if (restoreExistingCheckpoint && pointer.checkpointId !== restoreExistingCheckpoint) {
    throw new Error('安全点已改变，请刷新后重新选择。');
  }
  const previousRaw = storage.getItem(pointer.stateKey);
  const id = globalThis.crypto.randomUUID();
  const checkpointId = 'checkpoint-' + id;
  const nextStateKey = baseKey + ':restored-' + id;
  const stagedPhotos = [];
  let stagedState = false;
  let committed = false;
  try {
    const current = JSON.parse(previousRaw);
    const checkpoint = await buildWebBackup(store.normalizeState(current), readPhoto);
    await checkpoints.put(checkpointId, checkpoint);
    const staged = assignRestoredPhotoIds(backup.state, backup.photos, 'restore-' + id);
    const nextState = store.normalizeState(staged.state);
    for (const [photoId, blob] of staged.photos) {
      stagedPhotos.push(photoId);
      await writePhoto(photoId, blob);
    }
    const serialized = JSON.stringify(nextState);
    await checkpoints.withCommitGate(() => {
      if (storage.getItem(backupPointerKey(baseKey)) !== pointer.raw || storage.getItem(pointer.stateKey) !== previousRaw) {
        throw new Error('备份校验后，本机资料有新改动。请刷新页面，重新选择备份。');
      }
      storage.setItem(nextStateKey, serialized);
      stagedState = true;
      storage.setItem(backupPointerKey(baseKey), JSON.stringify({
        stateKey: nextStateKey, checkpointId, previousStateKey: pointer.stateKey,
      }));
      committed = true;
    });
  } finally {
    if (!committed) {
      for (const photoId of stagedPhotos) await removePhoto(photoId).catch(() => {});
      await checkpoints.remove(checkpointId).catch(() => {});
      if (stagedState) {
        try { storage.removeItem(nextStateKey); } catch { /* Active data still points to the original generation. */ }
      }
    }
  }
  if (pointer.checkpointId) await checkpoints.remove(pointer.checkpointId).catch(() => {});
  if (pointer.previousStateKey?.startsWith(baseKey + ':restored-')) {
    try { storage.removeItem(pointer.previousStateKey); } catch { /* Extra copy remains available on disk. */ }
  }
}

export async function readSafetyPoint(storage, baseKey, checkpoints = localCheckpoints) {
  const { checkpointId } = readBackupPointer(storage, baseKey);
  const blob = checkpointId && await checkpoints.get(checkpointId);
  if (!blob) throw new Error('本机没有可打开的恢复安全点。');
  return { backup: await readWebBackup(blob), checkpointId };
}
