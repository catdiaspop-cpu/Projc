import http from 'node:http';
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';

/* ────────────────────────────────────────────────────────────
   Мост между нашим веб-чатом и настоящим agy (Antigravity CLI).
   Зачем: agentrouter отвечает 401 на всё, что не похоже на
   поддерживаемый клиент. Прокси и браузер не проходят проверку,
   а настоящий agy — проходит: у него свои заголовки и свой поток.
   Поэтому здесь не подделка, а запуск реального бинаря.
   ──────────────────────────────────────────────────────────── */

const PORT     = Number(process.env.PORT || 8080);
const AGY_BIN  = process.env.AGY_BIN || 'agy';

/* Ключ и модель можно задать двумя способами:
   1) переменными окружения (server/.env)
   2) запросом POST /api/config — тогда их вводит сам сайт,
      и терминал трогать не нужно вовсе. */
let API_KEY = process.env.GEMINI_API_KEY || '';
let BASE    = process.env.GOOGLE_GEMINI_BASE_URL || 'https://agentrouter.org';
let TOKEN   = process.env.BRIDGE_TOKEN || '';
let MODEL   = process.env.AGY_MODEL || 'gemini-3.8-flash';
const MODE     = process.env.AGY_MODE || 'accept-edits';
const WORKDIR  = process.env.AGY_CWD || process.cwd();
const TIMEOUT  = Number(process.env.AGY_TIMEOUT_MS || 600000);
const EXTRA    = (process.env.AGY_ARGS || '').split(' ').filter(Boolean);

const log = (...a) => console.error('[bridge]', ...a);
const uid = () => 'chatcmpl-' + randomUUID().replace(/-/g, '').slice(0, 29);

function bearer(req) {
  return String(req.headers.authorization || '').replace(/^Bearer\s+/i, '').trim();
}

function authorized(req, path) {
  const key = bearer(req);
  // мост ещё не настроен — разрешаем прислать ключ
  if (!API_KEY) return path === '/api/config' || path === '/health';
  if (TOKEN && key === TOKEN) return true;      // пароль моста, если задан
  return key === API_KEY;                        // или сам ключ agentrouter
}

function send(res, code, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(code, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(body),
    'access-control-allow-origin': '*',
    'access-control-allow-headers': 'authorization,content-type',
    'access-control-allow-methods': 'GET,POST,OPTIONS',
  });
  res.end(body);
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let data = '';
    req.on('data', (c) => {
      data += c;
      if (data.length > 4_000_000) { reject(new Error('слишком большой запрос')); req.destroy(); }
    });
    req.on('end', () => resolve(data));
    req.on('error', reject);
  });
}

/** agy умеет только нативный Gemini-протокол.
 *  Всё остальное (gpt-*, claude-*, deepseek-*) отдаём напрямую в шлюз:
 *  из сервера запрос выглядит нормальным клиентом, без браузерных ограничений. */
function isGeminiModel(name) {
  return /gemini/i.test(String(name || ''));
}

async function pipeOpenAI(res, payload) {
  const url = BASE.replace(/\/+$/, '') + '/v1/chat/completions';
  const r = await fetch(url, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      authorization: 'Bearer ' + API_KEY,
      'user-agent': 'agent-chat-bridge/0.2',
      accept: payload.stream === false ? 'application/json' : 'text/event-stream',
    },
    body: JSON.stringify(payload),
  });

  const headers = {
    'content-type': r.headers.get('content-type') || 'application/json; charset=utf-8',
    'cache-control': 'no-cache, no-transform',
    'x-accel-buffering': 'no',
    'access-control-allow-origin': '*',
  };
  res.writeHead(r.status, headers);

  if (!r.body) {
    res.end(await r.text().catch(() => ''));
    return;
  }
  try {
    for await (const chunk of r.body) res.write(chunk);
  } catch (e) {
    log('обрыв потока шлюза:', e.message);
  }
  res.end();
}

/* ── Сборка промпта из истории сообщений ──────────────────
   agy -p работает без состояния, поэтому историю передаём
   как один текст. Формат простой и читаемый моделью.        */
function buildPrompt(messages) {
  const sys = messages.filter((m) => m.role === 'system').map((m) => m.content.trim()).filter(Boolean);
  const dialog = messages.filter((m) => m.role !== 'system');

  const parts = [];
  if (sys.length) parts.push('Инструкции:\n' + sys.join('\n\n'));

  if (dialog.length === 1 && dialog[0].role === 'user') {
    parts.push(dialog[0].content);
  } else {
    const lines = dialog.map((m) => {
      const who = m.role === 'assistant' ? 'Ассистент' : 'Пользователь';
      return `${who}: ${m.content}`;
    });
    parts.push('Продолжи диалог. Ответь на последнее сообщение пользователя.\n\n' + lines.join('\n\n'));
  }
  return parts.join('\n\n---\n\n');
}

/* ── Разбор NDJSON от agy ─────────────────────────────────
   Схема событий у agy закрытая и меняется между версиями,
   поэтому разбор терпимый: ищем текст в известных местах,
   а если ничего не нашли — берём финальный ответ целиком.  */
function extractText(obj) {
  if (!obj || typeof obj !== 'object') return '';
  const candidates = [
    obj.delta?.text, obj.delta?.content,
    obj.text, obj.content,
    obj.message?.content,
    obj.response,
  ];
  for (const c of candidates) if (typeof c === 'string' && c) return c;
  return '';
}

function looksFinal(obj) {
  const t = String(obj?.type || obj?.kind || obj?.event || '').toLowerCase();
  return t.includes('result') || t.includes('done') || t.includes('finish') || t.includes('complete');
}

function finalText(obj) {
  const c = [obj?.response, obj?.result?.response, obj?.result?.text, obj?.result, obj?.message?.content];
  for (const v of c) {
    if (typeof v === 'string' && v.trim()) return v;
  }
  return '';
}

/* ── Запуск agy ──────────────────────────────────────────── */
function runAgy(prompt, { onText, onRaw, signal } = {}) {
  const args = [
    '-p', prompt,
    '--output-format', 'stream-json',
    '--model', MODEL,
    '--mode', MODE,
    ...EXTRA,
  ];

  log('spawn:', AGY_BIN, args.slice(0, 4).join(' '), '…', 'model=' + MODEL, 'mode=' + MODE);

  const child = spawn(AGY_BIN, args, {
    cwd: WORKDIR,
    env: Object.assign({}, process.env, {
      GEMINI_API_KEY: API_KEY,
      GOOGLE_GEMINI_BASE_URL: BASE,
    }),
    stdio: ['ignore', 'pipe', 'pipe'],
  });

  let buf = '';
  let streamed = '';
  let stderr = '';
  let finalChunk = '';

  const timer = setTimeout(() => {
    log('таймаут, убиваю процесс');
    child.kill('SIGKILL');
  }, TIMEOUT);

  if (signal) signal.addEventListener('abort', () => child.kill('SIGTERM'));

  child.stdout.on('data', (chunk) => {
    buf += chunk.toString('utf8');
    let idx;
    while ((idx = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, idx).trim();
      buf = buf.slice(idx + 1);
      if (!line) continue;
      if (onRaw) onRaw(line);

      let obj;
      try { obj = JSON.parse(line); } catch { continue; }

      if (looksFinal(obj)) {
        // финальное событие: только запоминаем как запасной вариант,
        // иначе текст задвоится с уже отправленным потоком
        const f = finalText(obj);
        if (f) finalChunk = f;
      } else {
        const text = extractText(obj);
        if (text) { streamed += text; onText?.(text); }
      }
    }
  });

  child.stderr.on('data', (c) => {
    stderr += c.toString('utf8');
    if (stderr.length > 20000) stderr = stderr.slice(-20000);
  });

  return new Promise((resolve, reject) => {
    child.on('error', (e) => { clearTimeout(timer); reject(e); });
    child.on('close', (code) => {
      clearTimeout(timer);
      // остаток буфера
      const rest = buf.trim();
      if (rest) {
        try {
          const obj = JSON.parse(rest);
          if (looksFinal(obj)) {
            const f = finalText(obj);
            if (f && !streamed) finalChunk = f;
          } else {
            const t = extractText(obj);
            if (t) { streamed += t; onText?.(t); }
          }
        } catch { /* недописанная строка — игнорируем */ }
      }

      // если поток ничего не дал, но финальный ответ есть — отдаём его
      if (!streamed && finalChunk) { streamed = finalChunk; onText?.(finalChunk); }

      if (code !== 0 && !streamed) {
        reject(new Error(`agy завершился с кодом ${code}` + (stderr ? ': ' + stderr.slice(-600) : '')));
        return;
      }
      resolve({ text: streamed, stderr, code });
    });
  });
}

/* ── HTTP ────────────────────────────────────────────────── */
const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');
  const path = url.pathname;

  if (req.method === 'OPTIONS') {
    res.writeHead(204, {
      'access-control-allow-origin': '*',
      'access-control-allow-headers': 'authorization,content-type',
      'access-control-allow-methods': 'GET,POST,OPTIONS',
      'access-control-max-age': '86400',
    });
    return res.end();
  }

  if (path === '/health') {
    return send(res, 200, {
      ok: true,
      configured: Boolean(API_KEY),
      model: MODEL,
      mode: MODE,
      bin: AGY_BIN,
      base: BASE,
      auth: API_KEY ? 'по ключу agentrouter' : 'мост не настроен — пришли ключ на /api/config',
    });
  }

  // приём ключа с сайта: единственный шаг, который раньше делался в терминале
  if (path === '/api/config' && req.method === 'POST') {
    let body;
    try { body = JSON.parse(await readBody(req)); } catch { body = null; }
    if (!body || typeof body !== 'object') return send(res, 400, { error: { message: 'Нужен JSON' } });

    // защита от перезаписи чужим: если ключ уже задан, требуем его же
    // (пустой BRIDGE_TOKEN не считается разрешением!)
    if (API_KEY) {
      const given = bearer(req);
      const allowed = given === API_KEY || (TOKEN !== '' && given === TOKEN);
      if (!allowed) return send(res, 401, { error: { message: 'Мост уже настроен другим ключом' } });
    }

    if (typeof body.key === 'string' && body.key.trim()) API_KEY = body.key.trim();
    if (typeof body.model === 'string' && body.model.trim()) MODEL = body.model.trim();
    if (typeof body.base === 'string' && /^https?:\/\//.test(body.base)) BASE = body.base.replace(/\/+$/, '');
    if (typeof body.token === 'string' && body.token.trim()) TOKEN = body.token.trim();

    try {
      const fs = await import('node:fs/promises');
      await fs.writeFile('.env', [
        'BRIDGE_TOKEN=' + TOKEN,
        'GEMINI_API_KEY=' + API_KEY,
        'GOOGLE_GEMINI_BASE_URL=' + BASE,
        'AGY_MODEL=' + MODEL,
        'PORT=' + PORT,
      ].join('\n') + '\n', { mode: 0o600 });
    } catch (e) { log('не смог записать .env:', e.message); }

    log('конфиг обновлён через сайт: model=' + MODEL + ', base=' + BASE + ', ключ ' + (API_KEY ? 'задан' : 'нет'));
    return send(res, 200, { ok: true, configured: Boolean(API_KEY), model: MODEL, base: BASE });
  }

  if (!authorized(req, path)) {
    return send(res, 401, {
      error: { message: API_KEY ? 'Неверный ключ' : 'Мост не настроен: пришли ключ на /api/config' },
    });
  }

  if (path === '/v1/models' && req.method === 'GET') {
    // Если ключ уже есть — спрашиваем шлюз, что реально доступно этой группе.
    if (API_KEY) {
      try {
        const r = await fetch(BASE.replace(/\/+$/, '') + '/v1/models', {
          headers: { authorization: 'Bearer ' + API_KEY, 'user-agent': 'agent-chat-bridge/0.2' },
        });
        const j = await r.json().catch(() => null);
        const data = (j?.data || []).map((m) => ({ id: m.id, object: 'model', owned_by: 'gateway' }));
        if (data.length) return send(res, 200, { object: 'list', data });
      } catch (e) {
        log('список моделей шлюза недоступен:', e.message);
      }
    }
    return send(res, 200, {
      object: 'list',
      data: [{ id: MODEL, object: 'model', owned_by: 'agy-bridge' }],
    });
  }

  // отладка: сырой поток agy как есть
  if (path === '/api/raw' && req.method === 'POST') {
    const body = JSON.parse((await readBody(req)) || '{}');
    res.writeHead(200, {
      'content-type': 'text/plain; charset=utf-8',
      'cache-control': 'no-cache',
      'access-control-allow-origin': '*',
    });
    try {
      await runAgy(buildPrompt(body.messages || [{ role: 'user', content: body.prompt || 'ping' }]), {
        onRaw: (line) => res.write(line + '\n'),
      });
    } catch (e) {
      res.write('\n[ОШИБКА] ' + (e.message || e) + '\n');
    }
    return res.end();
  }

  if (path === '/v1/chat/completions' && req.method === 'POST') {
    let payload;
    try {
      payload = JSON.parse(await readBody(req));
    } catch {
      return send(res, 400, { error: { message: 'Некорректный JSON' } });
    }

    const messages = Array.isArray(payload.messages) ? payload.messages : [];
    if (!messages.length) return send(res, 400, { error: { message: 'Пустой messages' } });

    const model = payload.model || MODEL;

    // не-Gemini модели через агент не пойдут: у него только Gemini-протокол
    if (!isGeminiModel(model)) {
      log('проксирую в шлюз: model=' + model);
      try {
        return await pipeOpenAI(res, Object.assign({}, payload, { model }));
      } catch (e) {
        return send(res, 502, { error: { message: 'Шлюз недоступен: ' + (e.message || e) } });
      }
    }

    const prompt = buildPrompt(messages);
    const id = uid();
    const created = Math.floor(Date.now() / 1000);
    const wantStream = payload.stream !== false;

    const abort = new AbortController();
    req.on('close', () => abort.abort());

    if (!wantStream) {
      try {
        const out = await runAgy(prompt, { signal: abort.signal });
        return send(res, 200, {
          id, object: 'chat.completion', created, model,
          choices: [{ index: 0, message: { role: 'assistant', content: out.text }, finish_reason: 'stop' }],
          usage: { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 },
        });
      } catch (e) {
        return send(res, 500, { error: { message: String(e.message || e) } });
      }
    }

    res.writeHead(200, {
      'content-type': 'text/event-stream; charset=utf-8',
      'cache-control': 'no-cache, no-transform',
      connection: 'keep-alive',
      'x-accel-buffering': 'no',
      'access-control-allow-origin': '*',
    });

    const chunk = (delta, finish = null) => {
      res.write('data: ' + JSON.stringify({
        id, object: 'chat.completion.chunk', created, model,
        choices: [{ index: 0, delta, finish_reason: finish }],
      }) + '\n\n');
    };

    chunk({ role: 'assistant', content: '' });

    try {
      await runAgy(prompt, {
        signal: abort.signal,
        onText: (t) => chunk({ content: t }),
      });
      chunk({}, 'stop');
      res.write('data: [DONE]\n\n');
    } catch (e) {
      log('ошибка agy:', e.message);
      chunk({ content: '\n\n_[Ошибка: ' + String(e.message || e) + ']_' });
      chunk({}, 'stop');
      res.write('data: [DONE]\n\n');
    }
    return res.end();
  }

  send(res, 404, { error: { message: 'Нет такого пути: ' + path } });
});

server.listen(PORT, '0.0.0.0', () => {
  log(`мост поднят на 0.0.0.0:${PORT}`);
  log(`модель: ${MODEL}, режим: ${MODE}`);
  if (!TOKEN) log('ВНИМАНИЕ: BRIDGE_TOKEN не задан — мост открыт всем');
  if (!process.env.GEMINI_API_KEY) log('ВНИМАНИЕ: GEMINI_API_KEY не задан — agy не запустится');
});
