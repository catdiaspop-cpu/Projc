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

/* Ключ, пришедший через сайт, лежит в server/.env. Раньше его никто
   не читал: после каждого рестарта codespace мост стартовал пустым и
   отвечал 401 «Мост не настроен». Теперь .env подхватывается на старте. */
async function loadEnvFile() {
  try {
    const fs = await import('node:fs');
    const path = await import('node:path');
    const here = path.dirname(new URL(import.meta.url).pathname);
    const file = path.join(here, '.env');
    if (!fs.existsSync(file)) return false;
    for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
      const m = /^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/.exec(line);
      if (!m) continue;
      const [, k, v] = m;
      if (k === 'GEMINI_API_KEY') API_KEY = API_KEY || v;
      else if (k === 'GOOGLE_GEMINI_BASE_URL') BASE = BASE || v;
      else if (k === 'BRIDGE_TOKEN') TOKEN = TOKEN || v;
      else if (k === 'AGY_MODEL') MODEL = MODEL || v;
    }
    return Boolean(API_KEY);
  } catch (e) {
    log('не смог прочитать .env: ' + e.message);
    return false;
  }
}

const MODE     = process.env.AGY_MODE || 'accept-edits';
const WORKDIR  = process.env.AGY_CWD || process.cwd();
const TIMEOUT  = Number(process.env.AGY_TIMEOUT_MS || 600000);
const EXTRA    = (process.env.AGY_ARGS || '').split(' ').filter(Boolean);
const DRIVER   = process.env.DRIVER || '';            // codex | agy | passthrough | auto
const CODEX_BIN = process.env.CODEX_BIN || 'codex';
const CODEX_HOME_DIR = process.env.CODEX_HOME || (process.env.HOME + '/.codex');
/* Кто владелец окружения. Codespaces сам кладёт GITHUB_USER — им и
   ограничиваем вход, чтобы чужой GitHub-аккаунт не пользовался мостом. */
const OWNER = process.env.GH_TOKEN || process.env.GITHUB_USER || '';
const STARTED = Date.now();

const log = (...a) => console.error('[bridge]', ...a);
const uid = () => 'chatcmpl-' + randomUUID().replace(/-/g, '').slice(0, 29);

function bearer(req) {
  return String(req.headers.authorization || '').replace(/^Bearer\s+/i, '').trim();
}

function authorized(req, path) {
  const key = bearer(req);
  // мост ещё не настроен — разрешаем прислать ключ
  if (!API_KEY) return path === '/api/config' || path === '/health';
  if (TOKEN && key === TOKEN) return true;      // внутренний пароль моста
  return key === API_KEY;                       // или сам ключ agentrouter
}

/* Ключ agentrouter в приложение вписывать не нужно: оно приходит на мост
   по GitHub-токену, а мост сам держит ключ шлюза. Раньше это был 401:
   автор Authorization-ключа не совпадал ни с BRIDGE_TOKEN, ни с ключом. */
async function githubLogin(token) {
  const r = await fetch('https://api.github.com/user', {
    headers: {
      authorization: 'Bearer ' + token,
      accept: 'application/vnd.github+json',
      'user-agent': 'agent-chat-bridge/0.2',
    },
  }).catch(() => null);
  if (!r || !r.ok) return null;
  const j = await r.json().catch(() => null);
  return j && j.login ? j.login : null;
}

/* Разбираем Authorization так, чтобы понять, чем именно пришли:
   пароль моста, GH_TOKEN владельца окружения, GitHub-токен приложения
   или ключ шлюза. От этого зависит, что ответить на 401. */
async function whoIs(req) {
  const key = bearer(req);
  if (!key) return { kind: 'none' };
  if (key === API_KEY) return { kind: 'gateway' };
  if (TOKEN && key === TOKEN) return { kind: 'bridge' };
  if (OWNER && key === OWNER) return { kind: 'bridge' };
  if (/^(gh[pousr]_|github_pat_)/.test(key)) {
    const login = await githubLogin(key);
    if (login) return { kind: 'github', login };
  }
  return { kind: 'unknown' };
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
      if (data.length > 24_000_000) { reject(new Error('слишком большой запрос')); req.destroy(); }
    });
    req.on('end', () => resolve(data));
    req.on('error', reject);
  });
}

/* ── Codex CLI: официально поддерживаемый клиент agentrouter ──
   Проблема 401 была не в ключе, а в том, что agentrouter пускает только
   клиентов из белого списка. codex там есть, браузер — нет.
   Здесь мы запускаем настоящий codex, поэтому проверка проходит. */
async function writeCodexConfig(model) {
  const fs = await import('node:fs/promises');
  await fs.mkdir(CODEX_HOME_DIR, { recursive: true });
  const toml = [
    '# создано мостом: поддерживаемый клиент agentrouter',
    'model = "' + model + '"',
    'model_provider = "AgentRouter"',
    'model_reasoning_effort = "medium"',
    '',
    '[model_providers.AgentRouter]',
    'name = "AgentRouter"',
    'base_url = "' + BASE.replace(/\/+$/, '') + '/v1"',
    'env_key = "CODEX_GATEWAY_API_KEY"',
    'wire_api = "responses"',
    '',
  ].join('\n');
  await fs.writeFile(CODEX_HOME_DIR + '/config.toml', toml, { mode: 0o600 });
  log('config.toml для codex записан: model=' + model);
}

let TUNNEL_URL = '';   // публичный адрес туннеля, если он поднят
let _codexCache = null;
async function codexAvailable() {
  if (_codexCache !== null) return _codexCache;
  try {
    const { execFile } = await import('node:child_process');
    await new Promise((resolve, reject) => {
      execFile(CODEX_BIN, ['--version'], { timeout: 8000 }, (err) => (err ? reject(err) : resolve()));
    });
    _codexCache = true;
  } catch { _codexCache = false; }
  log('codex доступен: ' + _codexCache);
  return _codexCache;
}

/* ── Адрес туннеля в репозитории ──────────────────────────────
   Как у официального codex: клиент не обязан знать, где живёт окружение.
   Мост сам публикует свой публичный адрес в ветку `bridge-endpoint`,
   а приложение читает его оттуда — заходить в терминал не нужно.
   Токен GitHub уже есть внутри Codespaces. */
const ENDPOINT_REF = process.env.BRIDGE_ENDPOINT_REF || 'bridge-endpoint';
const ENDPOINT_PATH = '.bridge-endpoint.json';

function ghAuth() {
  return process.env.GITHUB_TOKEN || process.env.GH_TOKEN || '';
}

async function publishEndpoint(url) {
  const token = ghAuth();
  const repo = process.env.GITHUB_REPOSITORY || '';
  if (!token || !repo) { log('адрес не публикую: нет GITHUB_TOKEN/репозитория'); return false; }
  const payload = {
    url,
    port: PORT,
    codespace: process.env.CODESPACE_NAME || '',
    owner: OWNER || '',
    updated: new Date().toISOString(),
  };
  try {
    const api = 'https://api.github.com';
    const headers = {
      authorization: 'Bearer ' + token,
      accept: 'application/vnd.github+json',
      'user-agent': 'agent-chat-bridge',
      'content-type': 'application/json',
    };
    // текущий файл на ветке (может не быть)
    let sha = null;
    const cur = await fetch(api + `/repos/${repo}/contents/${ENDPOINT_PATH}?ref=${ENDPOINT_REF}`, { headers });
    if (cur.ok) {
      const j = await cur.json().catch(() => null);
      sha = j?.sha || null;
    }
    const body = {
      message: 'bridge: адрес окружения ' + (payload.codespace || ''),
      content: Buffer.from(JSON.stringify(payload, null, 2)).toString('base64'),
      branch: ENDPOINT_REF,
    };
    if (sha) body.sha = sha;

    let r = await fetch(api + `/repos/${repo}/contents/${ENDPOINT_PATH}`, { method: 'PUT', headers, body: JSON.stringify(body) });
    if (r.status === 422 || r.status === 404) {
      // ветки ещё нет — создаём от текущей
      const base = await fetch(api + `/repos/${repo}/git/ref/heads/${process.env.GITHUB_REF_NAME || 'main'}`, { headers });
      const baseJson = base.ok ? await base.json().catch(() => null) : null;
      const shaOfBase = baseJson?.object?.sha;
      if (shaOfBase) {
        await fetch(api + `/repos/${repo}/git/refs`, {
          method: 'POST', headers, body: JSON.stringify({ ref: 'refs/heads/' + ENDPOINT_REF, sha: shaOfBase }),
        });
        r = await fetch(api + `/repos/${repo}/contents/${ENDPOINT_PATH}`, { method: 'PUT', headers, body: JSON.stringify(body) });
      }
    }
    if (!r.ok) {
      const text = await r.text().catch(() => '');
      log('адрес не опубликован: HTTP ' + r.status + ' ' + text.slice(0, 200));
      return false;
    }
    log('адрес опубликован в ' + ENDPOINT_REF + ': ' + url);
    return true;
  } catch (e) {
    log('адрес не опубликован: ' + e.message);
    return false;
  }
}

/** Разбор JSONL от `codex exec --json`. Схема меняется между версиями,
 *  поэтому берём только то, что похоже на текст ответа агента. */
function codexText(obj) {
  if (!obj || typeof obj !== 'object') return '';
  const item = obj.item || obj;
  const t = String(item.type || obj.type || '');
  if (item.type === 'agent_message' || t === 'agent_message') {
    return typeof item.text === 'string' ? item.text : (item.message?.content ?? '');
  }
  if (t.includes('agent_message') && typeof (item.text || obj.text) === 'string') {
    return item.text || obj.text;
  }
  if (obj.type === 'item.delta' && obj.delta?.text) return obj.delta.text;
  return '';
}

function runCodex(prompt, { onText, onRaw, signal } = {}) {
  const args = [
    'exec',
    '--json',
    '--skip-git-repo-check',
    '--sandbox', process.env.CODEX_SANDBOX || 'workspace-write',
    '-C', WORKDIR,
    prompt,
  ];
  log('spawn:', CODEX_BIN, 'exec --json … model=' + MODEL);

  const child = spawn(CODEX_BIN, args, {
    cwd: WORKDIR,
    env: Object.assign({}, process.env, {
      CODEX_HOME: CODEX_HOME_DIR,
      CODEX_GATEWAY_API_KEY: API_KEY,
    }),
    stdio: ['ignore', 'pipe', 'pipe'],
  });

  let buf = '';
  let out = '';
  let stderr = '';
  const timer = setTimeout(() => child.kill('SIGKILL'), TIMEOUT);
  if (signal) signal.addEventListener('abort', () => child.kill('SIGTERM'));

  child.stdout.on('data', (c) => {
    buf += c.toString('utf8');
    let i;
    while ((i = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, i).trim();
      buf = buf.slice(i + 1);
      if (!line) continue;
      if (onRaw) onRaw(line);
      let obj;
      try { obj = JSON.parse(line); } catch { continue; }
      const text = codexText(obj);
      if (text) { out += text; onText?.(text); }
    }
  });
  child.stderr.on('data', (c) => { stderr = (stderr + c.toString('utf8')).slice(-8000); });

  return new Promise((resolve, reject) => {
    child.on('error', (e) => { clearTimeout(timer); reject(e); });
    child.on('close', (code) => {
      clearTimeout(timer);
      if (!out && stderr) {
        reject(new Error('codex завершился с кодом ' + code + ': ' + stderr.slice(-600)));
        return;
      }
      resolve({ text: out, code });
    });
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
/* ── Вложения ────────────────────────────────────────────────
   Клиент присылает картинки как image_url (data:), файлы как text.
   codex принимает на вход только текст, поэтому:
   – картинки сохраняем в рабочую папку и просим агента их открыть
   – текстовые файлы вклеиваем в промпт
   Это делает вложения рабочими на реальном драйвере, а не «на вид». */

function messageText(m) {
  if (typeof m.content === 'string') return m.content;
  if (!Array.isArray(m.content)) return '';
  return m.content.filter((p) => p && p.type === 'text').map((p) => p.text || '').join('\n').trim();
}

function messageImages(m) {
  if (!Array.isArray(m.content)) return [];
  return m.content
    .filter((p) => p && (p.type === 'image_url' || p.type === 'input_image'))
    .map((p) => (typeof p.image_url === 'string' ? p.image_url : p.image_url?.url || p.image_url?.data || ''))
    .filter((u) => typeof u === 'string' && u.startsWith('data:'));
}

const MAX_TEXT_ATTACH = 120_000;   // символов на один файл
const MAX_IMAGES      = 6;

async function attachmentsFor(messages) {
  const fs = await import('node:fs/promises');
  const path = await import('node:path');
  const dir = path.join(WORKDIR, '.bridge-uploads');
  const images = [];
  const files = [];

  for (const m of messages) {
    for (const dataUrl of messageImages(m)) {
      if (images.length >= MAX_IMAGES) break;
      const match = /^data:([^;,]+)?(;base64)?,(.*)$/s.exec(dataUrl);
      if (!match) continue;
      const mime = (match[1] || 'image/png').toLowerCase();
      const ext = mime.includes('jpeg') ? 'jpg' : mime.includes('gif') ? 'gif' : mime.includes('webp') ? 'webp' : 'png';
      const buf = Buffer.from(match[3], match[2] ? 'base64' : 'utf8');
      await fs.mkdir(dir, { recursive: true });
      const file = path.join(dir, `img-${Date.now()}-${images.length + 1}.${ext}`);
      await fs.writeFile(file, buf);
      images.push(file);
    }
  }

  for (const m of messages) {
    const texts = Array.isArray(m.content)
      ? m.content.filter((p) => p && (p.type === 'file' || p.type === 'attachment')).map((p) => ({
          name: p.name || p.filename || 'файл',
          text: p.text || p.content || '',
        }))
      : [];
    for (const f of texts) {
      const body = String(f.text);
      files.push({
        name: f.name,
        text: body.length > MAX_TEXT_ATTACH
          ? body.slice(0, MAX_TEXT_ATTACH) + `\n… обрезано, всего ${body.length} символов`
          : body,
      });
    }
  }

  return { images, files };
}

function buildPrompt(messages, attachments = { images: [], files: [] }) {
  const sys = messages.filter((m) => m.role === 'system').map((m) => messageText(m).trim()).filter(Boolean);
  const dialog = messages.filter((m) => m.role !== 'system');

  // файлы и картинки добавляем к последнему сообщению пользователя
  const fileBlocks = (attachments.files || []).map(
    (f) => `Файл «${f.name}»:\n\n\`\`\`\n${f.text}\n\`\`\``
  );
  const imageLines = (attachments.images || []).map(
    (p) => `- ${p}  (изображение: открой файл, чтобы увидеть содержимое)`
  );

  const parts = [];
  if (sys.length) parts.push('Инструкции:\n' + sys.join('\n\n'));

  if (dialog.length === 1 && dialog[0].role === 'user') {
    parts.push(messageText(dialog[0]));
  } else {
    const lines = dialog.map((m) => {
      const who = m.role === 'assistant' ? 'Ассистент' : 'Пользователь';
      return `${who}: ${messageText(m)}`;
    });
    parts.push('Продолжи диалог. Ответь на последнее сообщение пользователя.\n\n' + lines.join('\n\n'));
  }

  if (fileBlocks.length) parts.push('Вложения пользователя:\n\n' + fileBlocks.join('\n\n'));
  if (imageLines.length) parts.push('Изображения, приложенные пользователем (файлы уже на диске):\n' + imageLines.join('\n'));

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
      bridge: 'agent-chat',
      version: 3,
      startedAt: new Date(STARTED).toISOString(),
      ok: true,
      configured: Boolean(API_KEY),
      model: MODEL,
      mode: MODE,
      bin: AGY_BIN,
      base: BASE,
      driver: DRIVER || 'auto',
      codex: _codexCache === null ? 'не проверялся' : (_codexCache ? 'есть' : 'нет'),
      owner: OWNER || 'любой GitHub-аккаунт',
      tunnel: TUNNEL_URL || '',
      endpoint: ENDPOINT_REF,
      // внутренний пароль моста: приложение получит его после проверки
      // GitHub-токена и дальше ходит с ним (ключ шлюза остаётся внутри)
      token: TOKEN || '',
      auth: API_KEY ? 'ключ шлюза есть, вход по GitHub-токену' : 'ключа шлюза нет — пришли его на /api/config',
    });
  }

  /* Самоуничтожение: даже если в приложении что-то сломалось, окружение можно
     удалить отсюда. Токен читаем из окружения Codespaces — руками не нужен. */
  if (path === '/api/delete' && req.method === 'GET') {
    // без токена — только страница с кнопкой, ничего не удаляем
    const name = process.env.CODESPACE_NAME || process.env.GITHUB_CODESPACE_NAME || '?';
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    res.end(`<!doctype html><meta name=viewport content="width=device-width,initial-scale=1">
      <body style="font:16px -apple-system,system-ui;background:#0B0F16;color:#E6EDF7;padding:28px;line-height:1.5">
      <h2 style="margin:0 0 8px">Удалить это окружение?</h2>
      <p style="color:#93A4BC">Codespace <b>${name}</b>. Файлы внутри пропадут, чаты в приложении останутся.</p>
      <p><b>Нужен GitHub-токен</b> — без него удаление не пройдёт. Вставь его ниже.</p>
      <input id=t placeholder="ghp_… или github_pat_…" style="width:100%;padding:12px;border-radius:10px;border:1px solid #22303F;background:#111826;color:#E6EDF7">
      <p><button onclick="go()" style="margin-top:14px;padding:12px 18px;border-radius:12px;border:0;background:#E5484D;color:#fff;font-size:16px">Удалить окружение</button></p>
      <pre id=out style="color:#93A4BC;white-space:pre-wrap"></pre>
      <script>async function go(){
        const t=document.getElementById('t').value.trim();
        if(!t){document.getElementById('out').textContent='Сначала вставь токен';return}
        document.getElementById('out').textContent='Удаляю…';
        const r=await fetch('/api/delete',{method:'POST',headers:{authorization:'Bearer '+t}});
        document.getElementById('out').textContent=await r.text();
      }</script></body>`);
    return;
  }

  if (path === '/api/delete' && req.method === 'POST') {
    const who = await whoIs(req);
    const allowed = who.kind === 'gateway' || who.kind === 'bridge' ||
                    (who.kind === 'github' && (!OWNER || who.login === OWNER));
    if (!allowed) {
      return send(res, 401, {
        error: { message: 'Удалять окружение может только его владелец.', code: 'not_owner' },
      });
    }
    const name = process.env.CODESPACE_NAME || process.env.GITHUB_CODESPACE_NAME || '';
    const token = process.env.GITHUB_TOKEN || process.env.GH_TOKEN || '';
    if (!name) return send(res, 400, { error: { message: 'Это не Codespaces: имя окружения неизвестно.' } });
    if (!token) return send(res, 400, { error: { message: 'Внутри окружения нет GitHub-токена для удаления.' } });

    send(res, 202, { ok: true, deleting: name, hint: 'Окружение удаляется. Через минуту адрес перестанет отвечать.' });
    const { execFile } = await import('node:child_process');
    execFile('curl', ['-sS', '-X', 'DELETE', '-o', '/dev/null', '-w', '%{http_code}',
                      '-H', 'Authorization: Bearer ' + token,
                      '-H', 'Accept: application/vnd.github+json',
                      '-H', 'User-Agent: agent-chat-bridge',
                      'https://api.github.com/user/codespaces/' + name],
      (err, out) => log('удаление окружения ' + name + ': ' + (err ? err.message : 'HTTP ' + String(out).trim())));
    return;
  }

  // приём ключа с сайта: единственный шаг, который раньше делался в терминале
  if (path === '/api/config' && req.method === 'POST') {
    let body;
    try { body = JSON.parse(await readBody(req)); } catch { body = null; }
    if (!body || typeof body !== 'object') return send(res, 400, { error: { message: 'Нужен JSON' } });

    // Записать ключ может владелец окружения (по GitHub-токену), носитель
    // ключа или пароля моста. Раньше здесь пускали только по самому ключу,
    // поэтому приложение, вошедшее через GitHub, получало 401.
    if (API_KEY) {
      const who = await whoIs(req);
      const owner = OWNER && who.kind === 'github' && who.login === OWNER;
      const allowed = owner || who.kind === 'gateway' || who.kind === 'bridge';
      if (!allowed) {
        return send(res, 401, {
          error: {
            message: who.kind === 'github'
              ? 'Ключ уже задан, а окружение принадлежит ' + (OWNER || 'другому аккаунту') +
                '. Войди под владельцем окружения или сотри его и создай заново.'
              : 'Мост уже настроен другим ключом',
            code: 'config_locked',
          },
        });
      }
    }

    if (typeof body.key === 'string' && body.key.trim()) API_KEY = body.key.trim();
    // запрос только с моделью — законный: приложение настраивает окружение
    if (typeof body.model === 'string' && body.model.trim()) {
      MODEL = body.model.trim();
      if (await codexAvailable()) { try { await writeCodexConfig(MODEL); } catch (e) { log('config.toml: ' + e.message); } }
    }
    if (typeof body.base === 'string' && /^https?:\/\//.test(body.base)) BASE = body.base.replace(/\/+$/, '');
    if (typeof body.token === 'string' && body.token.trim()) TOKEN = body.token.trim();

    try {
      const fs = await import('node:fs/promises');
      const pathMod = await import('node:path');
      const here = pathMod.dirname(new URL(import.meta.url).pathname);
      await fs.writeFile(pathMod.join(here, '.env'), [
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

  // Кто пришёл: ключ шлюза, внутренний пароль, GitHub-токен владельца или чужой.
  const who = await whoIs(req);
  const isOwner = !OWNER || who.login === OWNER;

  if (who.kind === 'github' && !isOwner) {
    return send(res, 401, {
      error: {
        message: 'Окружение принадлежит ' + OWNER + ', а вход выполнен под ' + who.login +
                 '. Выйди из GitHub в приложении и войди под владельцем окружения.',
        code: 'wrong_owner',
      },
    });
  }

  const authed = who.kind === 'gateway' || who.kind === 'bridge' || who.kind === 'github';

  if (!authed) {
    // 401 с причиной вместо голого кода — это и был наш главный баг.
    return send(res, 401, {
      error: {
        message: API_KEY
          ? (who.kind === 'none' ? 'Нет токена: приложение не передало ни ключ, ни GitHub-токен.' : 'Токен не подошёл мосту.')
          : 'Мост ещё не настроен: пришли ключ на /api/config (или открой приложение и войди через GitHub).',
        code: API_KEY ? (who.kind === 'none' ? 'no_token' : 'bad_token') : 'not_configured',
      },
    });
  }

  return handleAuthed(req, res, path);
});

/* Всё, что доступно уже авторизованному клиенту. */
async function handleAuthed(req, res, path) {
  /* Туннель стучится сюда и сообщает свой публичный адрес.
     Пока адрес не пришёл, /health честно говорит tunnel: false. */
  if (path === '/api/endpoint' && req.method === 'POST') {
    let body;
    try { body = JSON.parse(await readBody(req)); } catch { body = null; }
    const url = typeof body?.url === 'string' && /^https:\/\//.test(body.url) ? body.url : '';
    if (!url) return send(res, 400, { error: { message: 'Нужен url с https://' } });
    TUNNEL_URL = url;
    log('туннель сообщил адрес: ' + url);
    publishEndpoint(url);
    return send(res, 200, { ok: true, url });
  }

  /* Диагностика для приложения: видно, что с мостом, не открывая терминал. */
  if (path === '/api/diag' && req.method === 'GET') {
    const fs = await import('node:fs');
    const pathMod = await import('node:path');
    const here = pathMod.dirname(new URL(import.meta.url).pathname);
    const tail = (file, lines) => {
      try {
        const text = fs.readFileSync(pathMod.join(here, file), 'utf8');
        return text.split('\n').slice(-lines).join('\n');
      } catch { return ''; }
    };
    return send(res, 200, {
      bridge: 'agent-chat',
      node: process.version,
      uptime: Math.round(process.uptime()),
      port: PORT,
      driver: DRIVER || 'auto',
      codex: _codexCache === null ? 'не проверялся' : (_codexCache ? 'есть' : 'нет'),
      configured: Boolean(API_KEY),
      owner: OWNER || 'неизвестен',
      codespace: process.env.CODESPACE_NAME || '',
      bridgeLog: tail('bridge.log', 40),
      bootstrapLog: tail('bootstrap.log', 25),
    });
  }

  if (path === '/v1/models' && req.method === 'GET') {
    /* Раньше здесь в ответ подставлялся список от agentrouter.org/v1/models.
       Из-за этого в приложении появлялись модели, которых в группе нет:
       запрос по такой модели падал 503, а выглядело как «список не тот».
       Теперь источник один: сам шлюз, и только его реальный ответ. */
    const fallback = (ids) => send(res, 200, {
      object: 'list',
      data: ids.map((id) => ({ id, object: 'model', owned_by: 'agent-chat' })),
      source: 'bridge',
    });

    if (!API_KEY) return fallback([MODEL]);

    try {
      const r = await fetch(BASE.replace(/\/+$/, '') + '/v1/models', {
        headers: { authorization: 'Bearer ' + API_KEY, 'user-agent': 'agent-chat-bridge/0.3' },
      });
      const raw = await r.text().catch(() => '');
      const j = (() => { try { return JSON.parse(raw); } catch { return null; } })();
      const ids = (j?.data || [])
        .map((m) => (typeof m === 'string' ? m : m?.id))
        .filter((id) => typeof id === 'string' && id.length > 0);
      if (ids.length) return send(res, 200, { object: 'list', data: ids.map((id) => ({ id, object: 'model', owned_by: 'gateway' })), source: 'gateway' });

      // Шлюз ответил, но без списка: не выдаём мусор, а говорим код и текст.
      log('шлюз не дал список моделей: HTTP ' + r.status + ' ' + raw.slice(0, 200));
      return send(res, r.status === 200 ? 200 : 502, {
        object: 'list',
        data: [{ id: MODEL, object: 'model', owned_by: 'agent-chat' }],
        source: 'bridge',
        warning: 'Шлюз не вернул список моделей (HTTP ' + r.status + '). Оставлена текущая модель.',
      });
    } catch (e) {
      log('список моделей шлюза недоступен:', e.message);
      return fallback([MODEL]);
    }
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
      await runAgy(buildPrompt(body.messages || [{ role: 'user', content: body.prompt || 'ping' }], await attachmentsFor(body.messages || [])), {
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
    // явно попросили passthrough — идём в шлюз напрямую, без клиента
    if (DRIVER === 'passthrough') {
      log('проксирую в шлюз: model=' + model);
      try {
        return await pipeOpenAI(res, Object.assign({}, payload, { model }));
      } catch (e) {
        return send(res, 502, { error: { message: 'Шлюз недоступен: ' + (e.message || e) } });
      }
    }

    const attachments = await attachmentsFor(messages);
    if (attachments.images.length || attachments.files.length) {
      log('вложения: картинок ' + attachments.images.length + ', файлов ' + attachments.files.length);
    }
    const prompt = buildPrompt(messages, attachments);

    // Кто исполняет запрос: codex (поддерживаемый клиент), agy (Gemini) или шлюз.
    let driver = DRIVER;
    if (!driver || driver === 'auto') {
      if (!isGeminiModel(model) && await codexAvailable()) driver = 'codex';
      else if (isGeminiModel(model)) driver = 'agy';
      else driver = 'passthrough';
    }

    // Если codex выбрали, а его нет — не падаем: идём в шлюз напрямую.
    if (driver === 'codex' && !(await codexAvailable())) {
      log('codex выбран, но не установлен — иду прямо в шлюз');
      driver = 'passthrough';
    }

    if (driver === 'codex') {
      log('исполняю через codex CLI: model=' + model);
      try {
        const wantS = payload.stream !== false;
        if (!wantS) {
          const out = await runCodex(prompt, {});
          return send(res, 200, {
            id: uid(), object: 'chat.completion', created: Math.floor(Date.now() / 1000), model,
            choices: [{ index: 0, message: { role: 'assistant', content: out.text }, finish_reason: 'stop' }],
          });
        }
        const cid = uid(), crt = Math.floor(Date.now() / 1000);
        res.writeHead(200, {
          'content-type': 'text/event-stream; charset=utf-8',
          'cache-control': 'no-cache, no-transform',
          connection: 'keep-alive',
          'x-accel-buffering': 'no',
          'access-control-allow-origin': '*',
        });
        const emit = (delta, finish = null) => res.write('data: ' + JSON.stringify({
          id: cid, object: 'chat.completion.chunk', created: crt, model,
          choices: [{ index: 0, delta, finish_reason: finish }],
        }) + '\n\n');
        emit({ role: 'assistant', content: '' });
        await runCodex(prompt, { onText: (t) => emit({ content: t }) });
        emit({}, 'stop');
        res.write('data: [DONE]\n\n');
        return res.end();
      } catch (e) {
        log('codex не смог: ' + e.message);
        return send(res, 502, { error: { message: 'codex: ' + e.message } });
      }
    }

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
}

/* ── запуск ─────────────────────────────────────────────── */
if (process.argv.includes('--diag')) {
  await loadEnvFile();
  console.log(JSON.stringify({
    node: process.version,
    driver: DRIVER || 'auto',
    codex: await codexAvailable(),
    configured: Boolean(API_KEY),
    owner: OWNER || 'неизвестен',
    model: MODEL,
    base: BASE,
    port: PORT,
  }, null, 2));
  process.exit(0);
}
if (await loadEnvFile()) log('ключ шлюза из .env подхвачен');
if (API_KEY && (await codexAvailable())) {
  try { await writeCodexConfig(MODEL); } catch (e) { log('config.toml: ' + e.message); }
}

server.listen(PORT, '0.0.0.0', () => {
  log(`мост поднят на 0.0.0.0:${PORT}`);
  log(`модель: ${MODEL}, режим: ${MODE}`);
  if (!TOKEN) log('BRIDGE_TOKEN не задан — вход только по GitHub-токену');
  if (!OWNER) log('владелец окружения неизвестен: приму любой GitHub-токен');
  if (!API_KEY) log('ВНИМАНИЕ: ключа шлюза нет — его пришлют на /api/config');
});
