const magic = 'BEAUTYBOX-WEB-BACKUP\n';
const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', { fatal: true });
const signature = encoder.encode(magic);
const headerSize = signature.length + 4;
const maxManifestSize = 8 * 1024 * 1024;
const tables = ['categories', 'brands', 'mediaAssets', 'products', 'productPhotos', 'productItems',
  'looks', 'lookPhotos', 'lookProductItems', 'wearReviews', 'routines', 'routineLogs',
  'productUsageLogs', 'skinDiaries'];
const photoReferenceFields = new Set(['assetId', 'coverAssetId']);
const object = (value) => value !== null && typeof value === 'object' && !Array.isArray(value);
const safeId = (value) => typeof value === 'string' && /^[a-zA-Z0-9_-]{1,160}$/.test(value);
const validSize = (value) => Number.isSafeInteger(value) && value > 0;

async function sha256(bytes) {
  if (!globalThis.crypto?.subtle) throw new Error('当前网页环境无法校验备份，请通过 HTTPS 打开妆匣。');
  const hashed = await globalThis.crypto.subtle.digest('SHA-256', bytes);
  return [...new Uint8Array(hashed)].map((byte) => byte.toString(16).padStart(2, '0')).join('');
}

function walkPhotoReferences(state, mapPhoto) {
  const pending = [state];
  while (pending.length) {
    const record = pending.pop();
    for (const [key, value] of Object.entries(record)) {
      if (photoReferenceFields.has(key) && value != null && value !== '') {
        record[key] = mapPhoto(value);
      } else if (key === 'photoAssetIds' && value != null) {
        if (!Array.isArray(value)) throw new Error('照片引用的格式无效。');
        record[key] = value.map(mapPhoto);
      } else if (object(value) || Array.isArray(value)) pending.push(value);
    }
  }
}

export function validateBackupState(state) {
  if (!object(state) || state.version !== 3 || !object(state.settings)) {
    throw new Error('这份备份的资料版本或设置不受支持。');
  }
  for (const table of tables) {
    const rows = state[table];
    if (!Array.isArray(rows) || rows.some((row) => !object(row) || !safeId(row.id))
        || new Set(rows.map(({ id }) => id)).size !== rows.length) {
      throw new Error('备份中的资料表缺失或记录标识无效。');
    }
  }
  for (const [table, key] of [['looks', 'tags'], ['routines', 'steps'], ['routineLogs', 'items'], ['skinDiaries', 'moodTags'], ['skinDiaries', 'photoAssetIds']]) {
    if (state[table].some((row) => row[key] != null && !Array.isArray(row[key]))) {
      throw new Error('备份的记录格式无效。');
    }
  }
  if (state.skinDiaries.some((diary) => !Array.isArray(diary.moodTags) ||
      !Array.isArray(diary.photoAssetIds) || typeof diary.createdAt !== 'string')) {
    throw new Error('备份中的肌肤日记缺少日期、标签或照片清单。');
  }
  const assets = new Map(state.mediaAssets.map((asset) => [asset.id, asset]));
  for (const asset of assets.values()) {
    if (asset.kind !== 'idb' && (asset.kind !== 'sample' || !safeId(asset.sampleKey))) {
      throw new Error('备份中有不支持的照片类型。');
    }
  }
  walkPhotoReferences(state, (id) => {
    if (!assets.has(id)) throw new Error('有记录指向备份中缺少的照片，无法完整还原。');
    return id;
  });
}

function fileHeader(length) {
  const bytes = new Uint8Array(headerSize);
  bytes.set(signature);
  new DataView(bytes.buffer).setUint32(signature.length, length);
  return bytes;
}

export async function buildWebBackup(state, readPhoto, now = new Date()) {
  validateBackupState(state);
  const { trashPendingAssets, ...archive } = state;
  const stateBytes = encoder.encode(JSON.stringify(archive));
  const photos = [];
  const attachments = [];
  for (const asset of state.mediaAssets.filter(({ kind }) => kind === 'idb')) {
    const photo = await readPhoto(asset.id);
    if (!photo?.size || (asset.byteSize > 0 && asset.byteSize !== photo.size)) {
      throw new Error('有已登记的照片无法读取，完整备份未生成。');
    }
    const mime = photo.type || asset.mimeType;
    if (typeof mime !== 'string' || !/^image\/[a-z0-9.+_-]+$/i.test(mime)) {
      throw new Error('有照片的文件类型无法识别。');
    }
    photos.push({ id: asset.id, bytes: photo.size, mime, hash: await sha256(await photo.arrayBuffer()) });
    attachments.push(photo);
  }
  const manifest = encoder.encode(JSON.stringify({
    version: 1,
    createdAt: now.toISOString(),
    state: { bytes: stateBytes.length, hash: await sha256(stateBytes) },
    photos,
  }));
  if (manifest.length > maxManifestSize) throw new Error('备份清单太大，无法在当前浏览器处理。');
  return new Blob([fileHeader(manifest.length), manifest, stateBytes, ...attachments], { type: 'application/octet-stream' });
}

async function verifiedPart(file, offset, entry) {
  if (!object(entry) || !validSize(entry.bytes) || entry.bytes > file.size - offset
      || typeof entry.hash !== 'string' || !/^[a-f0-9]{64}$/.test(entry.hash)) {
    throw new Error('备份文件长度或校验信息不正确。');
  }
  const part = file.slice(offset, offset + entry.bytes, entry.mime);
  const content = await part.arrayBuffer();
  if (await sha256(content) !== entry.hash) throw new Error('备份内容校验失败，文件可能已损坏。');
  return { part, content };
}

export async function readWebBackup(file) {
  const prefix = new Uint8Array(await file.slice(0, headerSize).arrayBuffer());
  if (prefix.length !== headerSize || signature.some((byte, index) => prefix[index] !== byte)) {
    throw new Error('请选择妆匣网页版生成的完整备份。');
  }
  const manifestSize = new DataView(prefix.buffer).getUint32(signature.length);
  let offset = headerSize + manifestSize;
  if (!validSize(manifestSize) || manifestSize > maxManifestSize || offset >= file.size) {
    throw new Error('备份清单长度无效。');
  }
  const manifest = JSON.parse(decoder.decode(await file.slice(headerSize, offset).arrayBuffer()));
  if (manifest?.version !== 1 || typeof manifest.createdAt !== 'string' ||
      !Number.isFinite(Date.parse(manifest.createdAt)) || !Array.isArray(manifest.photos)) {
    throw new Error('这份备份的文件版本不受支持。');
  }
  const statePart = await verifiedPart(file, offset, manifest.state);
  offset += manifest.state.bytes;
  const state = JSON.parse(decoder.decode(statePart.content));
  validateBackupState(state);
  const assets = new Map(state.mediaAssets.filter(({ kind }) => kind === 'idb').map((asset) => [asset.id, asset]));
  const photos = new Map();
  for (const entry of manifest.photos) {
    const asset = assets.get(entry?.id);
    if (!asset || photos.has(entry.id) || !/^image\/[a-z0-9.+_-]+$/i.test(entry.mime)
        || (asset.byteSize > 0 && asset.byteSize !== entry.bytes)) {
      throw new Error('备份照片重复、缺失或与资料不匹配。');
    }
    const { part } = await verifiedPart(file, offset, entry);
    photos.set(entry.id, part);
    offset += entry.bytes;
  }
  if (assets.size !== photos.size || offset !== file.size) throw new Error('备份的照片或文件长度不完整。');
  return { state, photos, createdAt: manifest.createdAt };
}

export function assignRestoredPhotoIds(state, photos, prefix) {
  const ids = new Map([...photos.keys()].map((id, index) => [id, prefix + '-photo-' + index]));
  const archive = structuredClone(state);
  delete archive.trashPendingAssets;
  for (const asset of archive.mediaAssets) {
    if (ids.has(asset.id)) asset.id = ids.get(asset.id);
  }
  walkPhotoReferences(archive, (id) => ids.get(id) ?? id);
  return { state: archive, photos: new Map([...photos].map(([id, blob]) => [ids.get(id), blob])) };
}
