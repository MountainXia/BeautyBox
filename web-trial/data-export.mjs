const encoder = new TextEncoder();
const zipLimit = 0xffffffff;
const crcTable = Uint32Array.from({ length: 256 }, (_, value) => {
  for (let bit = 0; bit < 8; bit++) {
    value = (value >>> 1) ^ (value & 1 ? 0xedb88320 : 0);
  }
  return value;
});

const imageExtensions = new Map([
  ['image/jpeg', 'jpg'], ['image/png', 'png'], ['image/webp', 'webp'],
  ['image/gif', 'gif'], ['image/heic', 'heic'], ['image/heif', 'heif'],
  ['image/bmp', 'bmp'], ['image/avif', 'avif'],
]);

// Store already compressed photographs without recompressing them.
async function archive(entries) {
  if (entries.length >= 0xffff) throw new Error('文件数量超过 ZIP 上限。');
  const parts = [];
  const directory = [];
  let offset = 0;
  let directorySize = 0;

  for (const [filename, content] of entries) {
    const name = encoder.encode(filename);
    if (offset + content.size + 30 + name.length >= zipLimit) {
      throw new Error('资料超过单个 ZIP 文件的大小上限。');
    }

    let crc = 0xffffffff;
    const reader = content.stream().getReader();
    try {
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        for (const byte of value) crc = (crc >>> 8) ^ crcTable[(crc ^ byte) & 0xff];
      }
    } finally {
      reader.releaseLock();
    }

    const local = new DataView(new ArrayBuffer(30));
    local.setUint32(0, 0x04034b50, true);
    local.setUint16(4, 20, true);
    local.setUint16(6, 0x0800, true);
    local.setUint16(12, 0x21, true); // Earliest valid DOS date.
    local.setUint32(14, (crc ^ 0xffffffff) >>> 0, true);
    local.setUint32(18, content.size, true);
    local.setUint32(22, content.size, true);
    local.setUint16(26, name.length, true);
    parts.push(local.buffer, name, content);

    const central = new DataView(new ArrayBuffer(46));
    central.setUint32(0, 0x02014b50, true);
    central.setUint16(4, 20, true);
    new Uint8Array(central.buffer).set(new Uint8Array(local.buffer, 4, 26), 6);
    central.setUint32(42, offset, true);
    directory.push(central.buffer, name);
    offset += 30 + name.length + content.size;
    directorySize += 46 + name.length;
  }

  if (offset + directorySize + 22 >= zipLimit) throw new Error('资料超过单个 ZIP 文件的大小上限。');
  const end = new DataView(new ArrayBuffer(22));
  end.setUint32(0, 0x06054b50, true);
  end.setUint16(8, entries.length, true);
  end.setUint16(10, entries.length, true);
  end.setUint32(12, directorySize, true);
  end.setUint32(16, offset, true);
  return new Blob([...parts, ...directory, end.buffer], { type: 'application/zip' });
}

export function csvCell(value) {
  let text = typeof value === 'object' && value !== null ? JSON.stringify(value) : String(value ?? '');
  if (typeof value === 'string' && /^[\s\uFEFF]*[=+\-@\t\r\n]/.test(text)) text = "'" + text;
  return '"' + text.replaceAll('"', '""') + '"';
}

const exportTables = [
  'categories', 'brands', 'mediaAssets', 'products', 'productPhotos', 'productItems',
  'looks', 'lookPhotos', 'lookProductItems', 'wearReviews', 'routines', 'routineLogs',
  'productUsageLogs', 'skinDiaries', 'settings',
];

export async function buildTablesArchive(state) {
  const entries = exportTables.flatMap((key) => {
    const rows = key === 'settings' ? [state.settings] : state[key];
    if (!rows?.length) return [];
    const columns = [...new Set(rows.flatMap(Object.keys))].sort();
    const lines = [columns.map(csvCell).join(','), ...rows.map((row) => (
      columns.map((column) => csvCell(Object.hasOwn(row, column) ? row[column] : null)).join(',')
    ))];
    return [[key + '.csv', new Blob(['\uFEFF', lines.join('\r\n'), '\r\n'])]];
  });
  return archive(entries);
}

export async function buildPhotosArchive(state, readBlob) {
  const entries = [];
  const manifest = [];
  const savedPhotos = state.mediaAssets.filter((asset) => asset.kind === 'idb');
  if (!savedPhotos.length) throw new Error('当前没有照片可导出。');
  for (const asset of savedPhotos) {
    const photo = await readBlob(asset.id);
    if (!photo?.size || (asset.byteSize > 0 && asset.byteSize !== photo.size)) {
      throw new Error('有照片无法完整读取，未生成 ZIP。');
    }
    const extension = imageExtensions.get(photo.type) || imageExtensions.get(asset.mimeType) || 'bin';
    const path = `photos/photo-${manifest.length + 1}.${extension}`;
    entries.push([path, photo]);
    manifest.push({ id: asset.id, path, mimeType: photo.type || asset.mimeType, byteSize: photo.size });
  }
  entries.unshift(['photos.json', new Blob([JSON.stringify(manifest, null, 2)])]);
  return archive(entries);
}

let downloadURL;

export function bindDataExports(container, { store, readBlob, toast }) {
  const output = container.querySelector('#me-archive-link');
  const buttons = [...container.querySelectorAll('[data-me-archive]')];
  for (const button of buttons) {
    button.addEventListener('click', async () => {
      for (const control of buttons) control.disabled = true;
      output.hidden = true;
      output.removeAttribute('href');
      if (downloadURL) URL.revokeObjectURL(downloadURL);
      downloadURL = undefined;
      try {
        const kind = button.dataset.meArchive;
        const state = structuredClone(store.state);
        const blob = kind === 'photos' ? await buildPhotosArchive(state, readBlob) : await buildTablesArchive(state);
        if (!output.isConnected) return;
        downloadURL = URL.createObjectURL(blob);
        output.href = downloadURL;
        output.download = `beautybox-${kind}-${Date.now()}.zip`;
        output.hidden = false;
        toast('导出文件已生成，请点击下载 ZIP');
      } catch (error) {
        if (output.isConnected) toast(error instanceof Error ? error.message : '生成 ZIP 失败。');
      } finally {
        for (const control of buttons) control.disabled = false;
      }
    });
  }
}
