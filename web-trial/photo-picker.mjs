export function renderPhotoPicker(id, { multiple = false } = {}) {
  return `<div class="row-wrap" data-photo-picker="${id}">
    <button type="button" class="btn btn-secondary btn-sm" data-photo-source="camera">拍照</button>
    <button type="button" class="btn btn-secondary btn-sm" data-photo-source="library">从相册选${multiple ? '（可多选）' : ''}</button>
    <input type="file" accept="image/*" capture="environment" data-photo-input="camera" hidden>
    <input type="file" accept="image/*" ${multiple ? 'multiple ' : ''}data-photo-input="library" hidden>
  </div>`;
}

export function bindPhotoPicker(scope, id, onSelect) {
  const picker = scope.querySelector(`[data-photo-picker="${id}"]`);
  if (!picker) return;
  for (const button of picker.querySelectorAll('[data-photo-source]')) {
    const input = picker.querySelector(`[data-photo-input="${button.dataset.photoSource}"]`);
    button.addEventListener('click', () => input.click());
    input.addEventListener('change', () => {
      const files = Array.from(input.files || []);
      input.value = '';
      if (files.length) onSelect(files);
    });
  }
}
