import { createHash } from 'node:crypto';
import { cp, mkdir, readFile, readdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { addWebTaxonomy } from './web-taxonomy.mjs';
import { applyWebCopy } from './web-copy.mjs';
import { applyWebExpiry } from './web-expiry.mjs';
import { applyWebLookRatings } from './web-look-ratings.mjs';
import { applyWebLookPhotos } from './web-look-photos.mjs';
import { applyWebLookRepeat } from './web-look-repeat.mjs';
import { applyWebLens, applyWebLensViews } from './web-lens.mjs';
import { applyWebSharePhoto } from './web-share-photo.mjs';
import { applyWebRecentLook } from './web-recent-look.mjs';
import { applyWebPhotoSources } from './web-photo-sources.mjs';
import { applyWebBackup } from './web-backup.mjs';
import { applyWebTrash } from './web-trash.mjs';
import { applyWebLensUsage } from './web-lens-usage.mjs';

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
if (process.argv.length !== 3) throw new Error('Usage: node scripts/build-web-trial.mjs <new output directory>');
const output = path.resolve(process.argv[2]);
const trial = path.join(output, 'web-trial');
const prototype = path.join(repo, 'prototype');
await mkdir(output);
await cp(prototype, output, { recursive: true });
await cp(prototype, path.join(output, 'prototype'), { recursive: true });
await cp(path.join(repo, 'web-trial/entry.html'), path.join(output, 'index.html'));
await mkdir(trial);
for (const name of ['index.html', 'manifest.webmanifest', 'styles', 'assets', 'js']) {
  await cp(path.join(prototype, name), path.join(trial, name), { recursive: true });
}

async function edit(file, replacements) {
  const target = path.join(trial, file);
  let source = await readFile(target, 'utf8');
  for (const [from, to] of replacements) {
    if (typeof from === 'string' ? !source.includes(from) : !from.test(source)) throw new Error(`${file}: missing source text ${from}`);
    source = source.replace(from, to);
  }
  await writeFile(target, source);
}

await edit('index.html', [
  ['交互原型（TASK 02）', '网页版'],
  ['TASK 02 交互原型（仅本地模拟，非正式 iOS 工程）', '网页版'],
  ['  <script type="module" src="./js/app.js', '  <script type="module" src="./offline.js"></script>\n  <script type="module" src="./js/app.js'],
]);

const manifestPath = path.join(trial, 'manifest.webmanifest');
const manifest = JSON.parse(await readFile(manifestPath, 'utf8'));
Object.assign(manifest, { id: './', start_url: './live.html', scope: './', name: '妆匣 BeautyBox 网页版' });
await writeFile(manifestPath, JSON.stringify(manifest, null, 2) + '\n');

await edit('js/store.js', [
  ["'beautybox_prototype_v1'", "'beautybox_web_trial_v1'"],
  ['const seed = this.normalizeState(createSeedData());\n    this.saveRawState(seed);', 'const seed = this.normalizeState(createEmptyState());\n    seed.settings.onboardingDismissed = false;\n    this.saveRawState(seed);'],
  ['BeautyBox 浏览器交互原型导出（模拟业务数据，非原生 SQLite）', 'BeautyBox 网页版记录导出（照片可单独导出）'],
  ["import { createSeedData }", "import { csvCell } from '../data-export.js';\nimport { createSeedData }"],
  [/  buildProductItemsCsv\(\) \{\n    const esc = \(v\) => \{[\s\S]*?\n    \};/, '  buildProductItemsCsv() {'],
  ["].map(esc).join(',');", "].map(csvCell).join(',');"],
]);
await edit('js/assets.js', [["'beautybox_prototype_media'", "'beautybox_web_trial_media'"]]);
await edit('js/diagnostics.js', [["'beautybox_prototype_diag_v1'", "'beautybox_web_trial_diag_v1'"]]);
await edit('js/app.js', [
  ['• 本网页为 <strong>TASK 02 浏览器交互原型</strong>：模拟数据保存在 <code>localStorage</code>，您选中的照片保存在 <code>IndexedDB</code>，与正式 iOS 原生工程隔离。', '• 记录和照片保存在当前设备的浏览器中。可在「我的」导出记录和照片；备份恢复功能仍在开发。<br/>\n            • 可在 iPhone 的 Safari 中添加到主屏幕。首次打开请保持联网，之后可断网使用。'],
]);
await edit('js/views/homeView.js', [
  [/            <button[^\n]+data-home-go-me="1">恢复演示数据<\/button>\n/, ''],
]);
await edit('js/views/meView.js', [
  ["import { esc, formatBytes }", "import { bindDataExports } from '../../data-export.js';\nimport { getMediaBlob } from '../assets.js';\nimport { esc, formatBytes }"],
  ['  container.querySelectorAll(\'[data-me-toggle]\')', '  bindDataExports(container, { store, readBlob: getMediaBlob, toast });\n  container.querySelectorAll(\'[data-me-toggle]\')'],
  [/      \$\{renderSection\(\{\n        id: 'sub',[\s\S]*?(?=      \$\{renderSection\(\{\n        id: 'privacy',)/, ''],
  [/      \$\{renderSection\(\{\n        id: 'reset',[\s\S]*?(?=    <\/div>\n  `;)/, ''],
  [/            <div style="margin-top:4px;">最近模拟备份：[\s\S]*?<\/div>/, '            <div>JSON 和 CSV 导出记录，照片单独导出。备份恢复仍在开发。</div>'],
  [/            <button[^\n]+id="me-mock-backup"[^\n]+\n[^\n]+id="me-mock-restore"[^\n]+\n[^\n]+id="me-icloud-info"[^\n]+\n/, '            <a id="me-archive-link" hidden>下载 ZIP</a>\n'],
  ['<button type="button" class="btn btn-secondary btn-sm" id="me-export-csv">导出明细 CSV</button>', '<button type="button" class="btn btn-secondary btn-sm" id="me-export-csv">导出产品明细 CSV</button>\n              <button type="button" class="btn btn-secondary btn-sm" data-me-archive="tables">导出 CSV 表格 ZIP</button>\n              <button type="button" class="btn btn-secondary btn-sm" data-me-archive="photos">导出照片 ZIP</button>'],
  ['浏览器原型业务数据存 <code>localStorage</code>，照片以 <code>Blob</code> 存 <code>IndexedDB</code>；正式 iOS 版保存在 App 私有沙盒（SQLite + GRDB）。', '网页资料与照片保存在当前设备的浏览器中。清除网站数据会影响本机记录。'],
  ["badge: '100% 离线'", "badge: '本机存储'"],
  ['beautybox-prototype-${Date.now()}', 'beautybox-web-trial-${Date.now()}'],
  ['已导出模拟业务数据 JSON', '已导出 JSON 记录（不含照片）'],
]);

await cp(path.join(repo, 'web-trial/offline.js'), path.join(trial, 'offline.js'));
await cp(path.join(repo, 'web-trial/data-export.mjs'), path.join(trial, 'data-export.js'));
await addWebTaxonomy({ repo, output: trial, edit });
await applyWebCopy(edit);
await applyWebExpiry(edit);
await applyWebLookRatings(edit);
await cp(path.join(repo, "web-trial/look-photo-editor.mjs"), path.join(trial, "look-photo-editor.js"));
await applyWebLookPhotos(edit);
await applyWebLookRepeat(edit);
await cp(path.join(repo, "web-trial/lens.mjs"), path.join(trial, "lens.js"));
await applyWebLens(edit);
await applyWebLensViews(edit);
await applyWebSharePhoto(edit);
for (const name of ["backup-file", "backup-storage", "backup-ui"]) {
  await cp(path.join(repo, "web-trial", name + ".mjs"), path.join(trial, name + ".js"));
}
await applyWebBackup(edit);
await cp(path.join(repo, "web-trial/lens-usage.mjs"), path.join(trial, "lens-usage.js"));
await applyWebLensUsage(edit);
for (const name of ['trash-model', 'trash-ui']) {
  await cp(path.join(repo, 'web-trial', name + '.mjs'), path.join(trial, name + '.js'));
}
await applyWebTrash(edit);
await cp(path.join(repo, 'web-trial/photo-picker.mjs'), path.join(trial, 'photo-picker.js'));
await applyWebPhotoSources(edit);
await applyWebRecentLook(edit);
const walker = async (dir) => {
  const entries = await readdir(dir, { withFileTypes: true });
  return (await Promise.all(entries.map((entry) => {
    const file = path.join(dir, entry.name);
    return entry.isDirectory() ? walker(file) : [file];
  }))).flat();
};
const worker = await readFile(path.join(repo, 'web-trial/sw.js'), 'utf8');
const files = (await walker(trial)).sort();
const assets = files.map((file) => './' + path.relative(trial, file).split(path.sep).join('/'));
const hash = createHash('sha256').update(worker);
for (const [index, file] of files.entries()) {
  hash.update(assets[index]).update('\0').update(await readFile(file)).update('\0');
}
const version = hash.digest('hex').slice(0, 16);
const release = `releases/${version}`;
const runtimeAssets = assets.filter((asset) => asset !== './index.html' && asset !== './manifest.webmanifest');
for (const asset of runtimeAssets) {
  const target = path.join(trial, release, asset);
  await mkdir(path.dirname(target), { recursive: true });
  await cp(path.join(trial, asset), target);
}
const html = await readFile(path.join(trial, 'index.html'), 'utf8');
await writeFile(path.join(trial, 'live.html'), html
  .replace(/((?:href|src)="\.\/)(?=(?:assets\/|styles\/|js\/|offline\.js))/g, `$1${release}/`));
const offlineAssets = [
  './live.html',
  './manifest.webmanifest',
  ...manifest.icons.map(({ src }) => src),
  ...runtimeAssets.map((asset) => `./${release}/${asset.slice(2)}`),
];
await writeFile(path.join(trial, 'sw.js'), worker
  .replaceAll('__BUILD_VERSION__', version)
  .replace('__PRECACHE_ASSETS__', JSON.stringify(offlineAssets)));
// Keep the recovery page outside the pre-cache so an older worker can never serve it.
await cp(path.join(repo, 'web-trial/update.html'), path.join(trial, 'update.html'));
console.log(`Prepared ${trial} (${offlineAssets.length} offline files)`);
