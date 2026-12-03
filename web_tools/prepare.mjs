import { copyFile, mkdir, readdir } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const tools = dirname(fileURLToPath(import.meta.url));
const modules = join(tools, 'node_modules');
const vendor = join(tools, '..', 'web', 'scanner', 'vendor');

const copies = [
  ['@zxing/library/umd/index.min.js', 'zxing.min.js'],
  ['@zxing/library/LICENSE', 'zxing.LICENSE.txt'],
  ['tesseract.js/LICENSE.md', 'tesseract.LICENSE.txt'],
  ['tesseract.js/dist/tesseract.min.js', 'tesseract.min.js'],
  ['tesseract.js/dist/tesseract.min.js.LICENSE.txt', 'tesseract.min.js.LICENSE.txt'],
  ['tesseract.js/dist/worker.min.js', 'worker.min.js'],
  ['tesseract.js/dist/worker.min.js.LICENSE.txt', 'worker.min.js.LICENSE.txt'],
  ['tesseract.js-core/LICENSE', 'core/LICENSE'],
  ['@tesseract.js-data/eng/4.0.0_best_int/eng.traineddata.gz', 'lang/eng.traineddata.gz'],
];

for (const name of await readdir(join(modules, 'tesseract.js-core'))) {
  if (name.endsWith('-lstm.wasm.js')) {
    copies.push([`tesseract.js-core/${name}`, `core/${name}`]);
  }
}

for (const [source, destination] of copies) {
  const target = join(vendor, destination);
  await mkdir(dirname(target), { recursive: true });
  await copyFile(join(modules, source), target);
}
