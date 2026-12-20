import http from 'node:http';

/* ────────────────────────────────────────────────────────────
   Прямой прокси к шлюзу: чат с телефона → agentrouter.
   Ничего не подделывает, ничего не подменяет: это обычный
   HTTP-клиент, как curl на твоём компьютере. Ключ лежит в
   переменных окружения и в браузер не попадает.

   Запуск:
     BASE=https://agentrouter.org KEY=sk-… PORT=8080 node passthrough.mjs
   ──────────────────────────────────────────────────────────── */

const PORT = Number(process.env.PORT || 8080);
const BASE = (process.env.BASE || 'https://agentrouter.org').replace(/\/+$/, '');
const KEY  = process.env.KEY || '';
const TOKEN = process.env.TOKEN || KEY;   // пароль моста; по умолчанию — сам ключ
const UA = process.env.UA || 'agent-chat-passthrough/1.0';

const log = (...a) => console.error('[pass]', ...a);

if (!KEY) { console.error('[pass] нет KEY — задай KEY=sk-…'); process.exit(1); }

const CORS = {
  'access-control-allow-origin': '*',
  'access-control-allow-headers': 'authorization,content-type',
  'access-control-allow-methods': 'GET,POST,OPTIONS',
  'access-control-max-age': '86400',
};

function auth(req) {
  const given = String(req.headers.authorization || '').replace(/^Bearer\s+/i, '').trim();
  return given === TOKEN || given === KEY;
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');

  if (req.method === 'OPTIONS') { res.writeHead(204, CORS); return res.end(); }

  if (url.pathname === '/health') {
    res.writeHead(200, Object.assign({ 'content-type': 'application/json' }, CORS));
    return res.end(JSON.stringify({ ok: true, base: BASE, configured: Boolean(KEY) }));
  }

  if (!auth(req)) {
    res.writeHead(401, Object.assign({ 'content-type': 'application/json' }, CORS));
    return res.end(JSON.stringify({ error: { message: 'Неверный ключ моста' } }));
  }

  // переносим путь как есть: /v1/models, /v1/chat/completions, /v1/messages …
  const target = BASE + url.pathname + (url.search || '');
  const headers = {
    // ключ подставляем всегда свой — клиент может прислать любой
    authorization: 'Bearer ' + KEY,
    'content-type': req.headers['content-type'] || 'application/json',
    accept: req.headers.accept || 'application/json',
    'user-agent': UA,
  };

  let body;
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    const chunks = [];
    let size = 0;
    for await (const c of req) {
      size += c.length;
      if (size > 8_000_000) { res.writeHead(413, CORS); return res.end('слишком большой запрос'); }
      chunks.push(c);
    }
    body = Buffer.concat(chunks);
    if (body.length) headers['content-length'] = String(body.length);
  }

  let upstream;
  try {
    upstream = await fetch(target, { method: req.method, headers, body });
  } catch (e) {
    log('шлюз недоступен:', e.message);
    res.writeHead(502, Object.assign({ 'content-type': 'application/json' }, CORS));
    return res.end(JSON.stringify({ error: { message: 'Шлюз недоступен: ' + e.message } }));
  }

  const outHeaders = Object.assign({}, CORS, {
    'content-type': upstream.headers.get('content-type') || 'application/json',
    'cache-control': 'no-cache, no-transform',
    'x-accel-buffering': 'no',
  });
  res.writeHead(upstream.status, outHeaders);

  if (!upstream.body) return res.end();

  // пробрасываем поток как есть — SSE со стримингом работает без буферизации
  try {
    for await (const chunk of upstream.body) res.write(chunk);
  } catch (e) {
    log('обрыв потока:', e.message);
  }
  res.end();
});

server.listen(PORT, '0.0.0.0', () => {
  log(`слушаю 0.0.0.0:${PORT}, шлюз: ${BASE}`);
  log('ключ шлюза задан, пароль моста: ' + (TOKEN === KEY ? 'тот же ключ' : 'отдельный'));
});
