import { createReadStream } from 'node:fs';
import { stat } from 'node:fs/promises';
import { createServer } from 'node:http';
import { dirname, extname, isAbsolute, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', 'build', 'web');
const route = '/v6/public/sync';
const port = Number(process.env.BOOTH_PWA_PORT ?? 8080);
const upstream = process.env.BOOTH_PWA_SYNC_URL
  ? new URL(process.env.BOOTH_PWA_SYNC_URL)
  : null;
if (upstream && (upstream.protocol !== 'https:' || upstream.pathname !== route ||
    upstream.username || upstream.password || upstream.search || upstream.hash)) {
  throw new Error('BOOTH_PWA_SYNC_URL must be the HTTPS public Booth Scan sync route.');
}

const types = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.wasm': 'application/wasm',
  '.ttf': 'font/ttf',
  '.woff2': 'font/woff2',
};

function reply(response, status, body) {
  response.writeHead(status, {
    'Content-Type': 'application/json',
    'Cache-Control': 'no-store',
  });
  response.end(JSON.stringify(body));
}

async function sync(request, response) {
  if (request.method !== 'POST') return reply(response, 405, {});
  if (request.headers.origin &&
      request.headers.origin !== `http://${request.headers.host}`) {
    return reply(response, 403, {});
  }
  if (!request.headers['content-type']?.startsWith('application/json')) {
    return reply(response, 415, {});
  }
  if (!upstream) return reply(response, 503, {});
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > 65536) return reply(response, 413, {});
    chunks.push(chunk);
  }
  const result = await fetch(upstream, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: Buffer.concat(chunks),
    redirect: 'error',
    signal: AbortSignal.timeout(24000),
  });
  response.writeHead(result.status, {
    'Content-Type': 'application/json',
    'Cache-Control': 'no-store',
  });
  response.end(await result.text());
}

const server = createServer(async (request, response) => {
  try {
    const url = new URL(request.url, 'http://localhost');
    if (url.pathname === route) return await sync(request, response);
    if (request.method !== 'GET' && request.method !== 'HEAD') {
      return reply(response, 405, {});
    }
    const path = resolve(root, '.' + decodeURIComponent(url.pathname === '/' ? '/index.html' : url.pathname));
    const fromRoot = relative(root, path);
    if (fromRoot.startsWith('..') || isAbsolute(fromRoot)) {
      return reply(response, 404, {});
    }
    const file = await stat(path).catch(() => null);
    if (!file?.isFile()) return reply(response, 404, {});
    response.writeHead(200, {
      'Content-Type': types[extname(path)] ?? 'application/octet-stream',
      'Content-Length': file.size,
      'Cache-Control': 'no-cache',
    });
    if (request.method === 'HEAD') return response.end();
    createReadStream(path).pipe(response);
  } catch (error) {
    if (!response.headersSent) reply(response, 502, {});
    else response.destroy(error);
  }
});

await stat(resolve(root, 'service-worker.js'));
server.listen(port, '127.0.0.1', () => {
  console.log(`Booth Scan PWA preview: http://localhost:${port}`);
});
