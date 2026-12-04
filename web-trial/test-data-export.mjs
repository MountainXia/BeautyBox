import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { buildPhotosArchive, buildTablesArchive } from './data-export.mjs';

const dir = await mkdtemp(path.join(tmpdir(), 'beautybox-export-'));
try {
  const bytes = Uint8Array.of(137, 80, 78, 71);
  const photo = new Blob([bytes], { type: 'image/png' });
  const state = {
    mediaAssets: [
      { kind: 'idb', id: '../../private', mimeType: 'image/png', byteSize: bytes.length },
      { kind: 'sample', id: 'placeholder' },
    ],
    settings: { onboardingDismissed: true },
    products: [{ name: '唇膏, 带"引号"', shade: '  =1+1', price: -100 }],
    looks: [{ id: 'look1', notes: '第一行\n第二行' }],
    lookProductItems: [{ snapshot: { productName: '删除后的快照' } }],
    skinDiaries: [{ photoAssetIds: ['../../private'] }],
  };
  await assert.rejects(buildPhotosArchive({ mediaAssets: [] }, async () => null), /没有照片/);
  await assert.rejects(buildPhotosArchive(state, async () => null), /无法完整读取/);
  await assert.rejects(buildPhotosArchive(state, async () => new Blob(['x'])), /无法完整读取/);
  const photos = await buildPhotosArchive(state, async (id) => {
    assert.equal(id, '../../private');
    return photo;
  });
  const tables = await buildTablesArchive(state);
  for (const [name, blob] of [['photos.zip', photos], ['tables.zip', tables]]) {
    assert.equal(blob.type, 'application/zip');
    await writeFile(path.join(dir, name), Buffer.from(await blob.arrayBuffer()));
  }
  // Use an independent ZIP reader to validate the archive directory and every CRC.
  execFileSync('python3', ['-c', `
import csv, io, json, pathlib, sys, zipfile

folder = pathlib.Path(sys.argv[1])
with zipfile.ZipFile(folder / 'photos.zip') as archive:
    assert archive.testzip() is None
    assert archive.namelist() == ['photos.json', 'photos/photo-1.png']
    assert archive.read('photos/photo-1.png') == bytes([137, 80, 78, 71])
    assert json.loads(archive.read('photos.json'))[0]['id'] == '../../private'
with zipfile.ZipFile(folder / 'tables.zip') as archive:
    assert archive.testzip() is None
    def row(name):
        contents = archive.read(name + '.csv').decode('utf-8-sig')
        return next(csv.DictReader(io.StringIO(contents)))
    assert row('products') == {'name': '唇膏, 带"引号"', 'price': '-100', 'shade': "'  =1+1"}
    assert row('looks')['notes'] == '第一行\\n第二行'
    assert json.loads(row('lookProductItems')['snapshot'])['productName'] == '删除后的快照'
    assert json.loads(row('skinDiaries')['photoAssetIds']) == ['../../private']
`, dir], { stdio: 'inherit' });
  console.log('Web data export verified: ZIP CRC, photo links, missing media and CSV contents');
} finally {
  await rm(dir, { recursive: true, force: true });
}
