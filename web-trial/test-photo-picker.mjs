import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import path from 'node:path';

const site = process.argv[2];
if (!site) throw new Error('Usage: node web-trial/test-photo-picker.mjs <built Pages directory>');
const source = await readFile(path.join(site, 'web-trial/photo-picker.js'), 'utf8');
const { renderPhotoPicker, bindPhotoPicker } = await import('data:text/javascript,' + encodeURIComponent(source));

for (const multiple of [false, true]) {
  const markup = renderPhotoPicker('test', { multiple });
  assert.match(markup, /type="button"[^>]*data-photo-source="camera"/);
  assert.match(markup, /type="button"[^>]*data-photo-source="library"/);
  const [camera, library] = markup.match(/<input[^>]+>/g);
  assert.match(camera, /capture="environment"/);
  assert.doesNotMatch(camera, /multiple/);
  assert.doesNotMatch(library, /capture/);
  assert.equal(library.includes('multiple'), multiple);
}

function controls(photoSource) {
  const button = new EventTarget();
  button.dataset = { photoSource };
  const input = new EventTarget();
  let opens = 0;
  input.click = () => { opens++; };
  input.files = [];
  input.value = '';
  function choose(files) {
    input.files = files;
    input.value = files[0] || '';
    input.dispatchEvent(new Event('change'));
  }
  return { input, button, choose, opened: () => opens };
}

const camera = controls('camera');
const library = controls('library');
const picker = {
  querySelectorAll: () => [camera.button, library.button],
  querySelector: (selector) => selector.includes('camera') ? camera.input : library.input,
};
const picked = [];
bindPhotoPicker({ querySelector: () => picker }, 'test', (files) => picked.push(files));
camera.button.dispatchEvent(new Event('click'));
assert.equal(camera.opened(), 1);
assert.equal(library.opened(), 0);
camera.choose([]);
assert.deepEqual(picked, [], 'cancel leaves earlier selections intact');
camera.choose(['sample.jpg']);
library.button.dispatchEvent(new Event('click'));
assert.equal(library.opened(), 1);
library.choose(['first.png', 'second.png']);
camera.choose(['sample.jpg']);
assert.deepEqual(picked, [['sample.jpg'], ['first.png', 'second.png'], ['sample.jpg']]);
assert.equal(camera.input.value, '');
assert.equal(library.input.value, '');

console.log('Web photo picker verified: separate native chooser routes, multiple album photos, cancellation and reselection');
