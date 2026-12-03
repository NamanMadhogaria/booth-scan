import { createHash } from 'node:crypto';
import { readFile, readdir, writeFile } from 'node:fs/promises';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const tools = dirname(fileURLToPath(import.meta.url));
const build = join(tools, '..', 'build', 'web');
const files = [];

async function collect(folder) {
  for (const entry of await readdir(folder, { withFileTypes: true })) {
    const path = join(folder, entry.name);
    if (entry.isDirectory()) {
      await collect(path);
    } else if (entry.isFile()) {
      const key = relative(build, path).replaceAll('\\', '/');
      // This build uses Dart's JavaScript target and Flutter's CanvasKit renderer.
      if (/\.(map|symbols|LICENSE\.txt)$/.test(key) ||
          /^canvaskit\/(skwasm|wimp)/.test(key) ||
          key === '.last_build_id' ||
          ['service-worker.js', 'flutter_service_worker.js'].includes(key)) continue;
      files.push(key);
    }
  }
}

await collect(build);
files.sort();
for (const file of ['index.html', 'flutter_bootstrap.js', 'sqlite3.wasm',
  'sqflite_sw.js', 'scanner/vendor/lang/eng.traineddata.gz']) {
  if (!files.includes(file)) throw new Error(`Offline build is missing ${file}`);
}
const template = await readFile(join(tools, 'service-worker.js'), 'utf8');
const hash = createHash('sha256').update(template);
for (const file of files) hash.update(file).update(await readFile(join(build, file)));
const result = template
  .replace('__BUILD_HASH__', hash.digest('hex').slice(0, 20))
  .replace('__OFFLINE_ASSETS__', JSON.stringify(files, null, 2));
await writeFile(join(build, 'service-worker.js'), result);
console.log(`Packaged ${files.length} offline assets.`);
