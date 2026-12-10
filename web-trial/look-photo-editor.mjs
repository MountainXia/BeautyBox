import { buildCategoryPlaceholderUrl, getSampleArtworkOptions } from './js/assets.js';
import { esc } from './js/components/ui.js';

export function mountLookPhotoEditor(container, store, originalIds, onChange) {
  const input = container.querySelector('input[type=file]');
  const list = container.querySelector('[data-look-photo-list]');
  const samples = getSampleArtworkOptions();
  const photos = originalIds.map((id) => ({ id }));
  const previewURLs = new Set();

  const render = () => {
    list.innerHTML = photos.map((photo, index) => {
      const url = photo.url || store.getAssetUrl(photo.id) || buildCategoryPlaceholderUrl('妆容');
      const role = index === 0 ? '主图' : `细节图 ${index}`;
      return `
        <div class="row-wrap" data-look-photo-row>
          <img src="${esc(url)}" alt="${role}" style="width:56px;height:56px;object-fit:cover;border-radius:8px;" />
          <span class="muted-note">${role}</span>
          ${index ? `<button type="button" class="btn btn-secondary btn-sm" data-look-photo-main="${index}">设为主图</button>` : ''}
          <button type="button" class="btn btn-secondary btn-sm" data-look-photo-remove="${index}" aria-label="移除${role}">移除</button>
        </div>`;
    }).join('');
  };
  const changed = () => {
    render();
    onChange();
  };

  input.addEventListener('change', () => {
    for (const file of input.files) {
      const url = URL.createObjectURL(file);
      previewURLs.add(url);
      photos.push({ file, url });
    }
    if (input.files.length) changed();
    input.value = '';
  });

  container.addEventListener('click', (event) => {
    const button = event.target.closest('button');
    if (!button) return;
    if (button.hasAttribute('data-look-photo-main')) {
      const [photo] = photos.splice(Number(button.dataset.lookPhotoMain), 1);
      if (photo) photos.unshift(photo);
      changed();
    }
    if (button.hasAttribute('data-look-photo-remove')) {
      const [photo] = photos.splice(Number(button.dataset.lookPhotoRemove), 1);
      if (photo?.file) {
        URL.revokeObjectURL(photo.url);
        previewURLs.delete(photo.url);
      }
      changed();
    }
    if (button.dataset.pickSample) {
      const sample = samples.find(({ key }) => key === button.dataset.pickSample);
      if (sample && !photos.some(({ sampleKey, id }) => sampleKey === sample.key ||
          store.state.mediaAssets.some((asset) => asset.id === id && asset.sampleKey === sample.key))) {
        photos.push({ sampleKey: sample.key, url: sample.url });
        changed();
      }
    }
  });
  render();

  return {
    dispose() {
      for (const url of previewURLs) URL.revokeObjectURL(url);
      previewURLs.clear();
    },
    async saveAssets(created) {
      const ids = [];
      for (const photo of photos) {
        if (photo.id) {
          ids.push(photo.id);
        } else if (photo.file) {
          const asset = await store.addImageFileAsset(photo.file);
          ids.push(asset.id);
          created.push(asset.id);
        } else {
          const match = store.state.mediaAssets.find((asset) => asset.kind === 'sample' && asset.sampleKey === photo.sampleKey);
          if (match) {
            ids.push(match.id);
          } else {
            const id = 'asset-' + crypto.randomUUID();
            store.state.mediaAssets.push({
              id, kind: 'sample', sampleKey: photo.sampleKey, mimeType: 'image/svg+xml', createdAt: new Date().toISOString(),
            });
            ids.push(id);
            created.push(id);
          }
        }
      }
      return ids;
    },
  };
}
