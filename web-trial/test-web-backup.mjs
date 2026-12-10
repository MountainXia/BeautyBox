import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { cp, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const site = process.argv[2];
if (!site) throw new Error('Usage: node web-trial/test-web-backup.mjs <built Pages directory>');
const temp = await mkdtemp(path.join(tmpdir(), 'beautybox-backup-'));
try {
  globalThis.crypto ??= webcrypto;
  await cp(path.join(site, 'web-trial'), temp, { recursive: true });
  await writeFile(path.join(temp, 'package.json'), '{"type":"module"}');
  const load = (name) => import(pathToFileURL(path.join(temp, name)));
  const { PrototypeStore, STORAGE_KEY } = await load('js/store.js');
  const { buildWebBackup, readWebBackup } = await load('backup-file.js');
  const { backupPointerKey, readBackupPointer, restoreWebBackup, readSafetyPoint } = await load('backup-storage.js');
  const raw = new Map();
  const blobs = new Map();
  const recovery = new Map();
  let rejectPointer = false;
  const storage = {
    getItem: (key) => raw.get(key) ?? null,
    setItem: (key, value) => {
      if (rejectPointer && key === backupPointerKey(STORAGE_KEY)) throw new Error('无空间写入');
      raw.set(key, value);
    },
    removeItem: (key) => raw.delete(key),
  };
  const store = new PrototypeStore({ storage });
  const safety = {
    put: async (key, value) => recovery.set(key, value),
    get: async (key) => recovery.get(key),
    remove: async (key) => recovery.delete(key),
    withCommitGate: async (commit) => commit(),
  };
  const pointer = () => readBackupPointer(storage, STORAGE_KEY);
  const addPhoto = (state, id, content) => {
    const blob = new Blob([content], { type: 'image/png' });
    blobs.set(id, blob);
    state.mediaAssets.push({ id, kind: 'idb', byteSize: blob.size, mimeType: blob.type });
  };
  addPhoto(store.state, 'old-photo', 'old pixels');
  store.state.settings.nearExpiryDays = 30;
  store.state.skinDiaries.push({ id: 'old-diary', diaryDate: '2026-12-10', createdAt: '2026-12-10T12:00:00Z', moodTags: [], photoAssetIds: ['old-photo'], notes: '旧日记' });
  store.persist();
  const dataset = structuredClone(store.state);
  addPhoto(dataset, 'new-photo', 'new pixels');
  dataset.settings.nearExpiryDays = 60;
  dataset.skinDiaries[0].photoAssetIds.push('new-photo');
  dataset.skinDiaries[0].notes = '备份中的日记';
  dataset.looks.push({ id: 'backup-look', name: '备份妆容', coverAssetId: 'new-photo', tags: [] });
  dataset.lookPhotos.push({ id: 'backup-look-photo', lookId: 'backup-look', assetId: 'new-photo', sortOrder: 0 });
  const readPhoto = async (id) => blobs.get(id);
  const writePhoto = async (id, blob) => blobs.set(id, blob);
  const removePhoto = async (id) => blobs.delete(id);

  await assert.rejects(buildWebBackup(dataset, async () => null), /无法读取/);
  await assert.rejects(buildWebBackup({ ...dataset, lookPhotos: [{ id: 'dangling', assetId: 'not-in-backup' }] }, readPhoto), /缺少的照片/);
  const file = await buildWebBackup(dataset, readPhoto);
  assert.equal((await readWebBackup(file)).photos.size, 2);
  await assert.rejects(readWebBackup(file.slice(0, file.size - 1)), /长度|不完整/);
  const broken = new Uint8Array(await file.arrayBuffer());
  broken[broken.length - 1] ^= 1;
  await assert.rejects(readWebBackup(new Blob([broken])), /校验失败/);
  await assert.rejects(readWebBackup(new Blob(['{"state":{}}'])), /网页版生成/);

  const restore = async (from, owner = store, options = {}) => {
    await restoreWebBackup({ backup: await readWebBackup(from), store: owner, baseKey: STORAGE_KEY,
      readPhoto, writePhoto, removePhoto, checkpoints: safety, ...options });
  };
  const legacy = storage.getItem(STORAGE_KEY);
  let staged = 0;
  await assert.rejects(restore(file, store, {
    writePhoto: async (id, blob) => {
      if (++staged === 2) throw new Error('模拟照片写入失败');
      await writePhoto(id, blob);
    },
  }), /模拟照片写入失败/);
  assert.equal(storage.getItem(STORAGE_KEY), legacy);
  assert.equal(pointer().checkpointId, null);
  assert.equal(recovery.size, 0);
  assert.equal([...blobs.keys()].filter((id) => id.startsWith('restore-')).length, 0);

  rejectPointer = true;
  await assert.rejects(restore(file), /无空间写入/);
  rejectPointer = false;
  assert.equal(pointer().stateKey, STORAGE_KEY);
  assert.equal(storage.getItem(STORAGE_KEY), legacy);
  assert.equal([...raw.keys()].filter((id) => id.includes(':restored-')).length, 0);

  await assert.rejects(restore(file, store, {
    writePhoto: async (id, blob) => {
      await writePhoto(id, blob);
      const current = JSON.parse(storage.getItem(STORAGE_KEY));
      current.settings.nearExpiryDays = 45;
      storage.setItem(STORAGE_KEY, JSON.stringify(current));
    },
  }), /本机资料有新改动/);
  assert.equal(pointer().stateKey, STORAGE_KEY);

  await restore(file);
  assert.notEqual(pointer().stateKey, STORAGE_KEY);
  assert.throws(() => store.persist(), /另一个页面已恢复/);
  const reopened = new PrototypeStore({ storage });
  assert.equal(reopened.state.settings.nearExpiryDays, 60);
  assert.equal(reopened.state.skinDiaries[0].notes, '备份中的日记');
  const newId = reopened.state.looks[0].coverAssetId;
  assert.equal(reopened.state.lookPhotos[0].assetId, newId);
  assert.ok(reopened.state.skinDiaries[0].photoAssetIds.includes(newId));
  assert.notEqual(newId, 'new-photo');
  assert.equal(await blobs.get(newId).text(), 'new pixels');
  assert.equal(await blobs.get('old-photo').text(), 'old pixels');

  const prior = await readSafetyPoint(storage, STORAGE_KEY, safety);
  await restoreWebBackup({ ...prior, store: reopened, baseKey: STORAGE_KEY, readPhoto, writePhoto, removePhoto,
    checkpoints: safety, restoreExistingCheckpoint: prior.checkpointId });
  const reverted = new PrototypeStore({ storage });
  assert.equal(reverted.state.settings.nearExpiryDays, 45);
  assert.equal(reverted.state.skinDiaries[0].notes, '旧日记');
  assert.equal(await blobs.get(reverted.state.skinDiaries[0].photoAssetIds[0]).text(), 'old pixels');
  assert.equal(recovery.size, 1);
  console.log('Web full backup verified: checksums, all photo references, staged failure, stale tabs and reversible checkpoint');
} finally {
  await rm(temp, { recursive: true, force: true });
}
