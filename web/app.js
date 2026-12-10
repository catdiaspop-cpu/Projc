/* Agent Chat — мобильный клиент к OpenAI-совместимому шлюзу.
 * Всё на клиенте: ключ в localStorage, запросы напрямую в шлюз (fetch, SSE).
 * Никакого бэкенда — поэтому работает с GitHub Pages. */
(() => {
  'use strict';

  const LS = {
    cfg: 'ac.cfg.v1',
    sessions: 'ac.sessions.v1',
    active: 'ac.active.v1',
  };

  const DEFAULT_CFG = { base: 'https://agentrouter.org/v1', key: '', model: 'gpt-6.2-astra', system: '' };

  const $ = (id) => document.getElementById(id);
  const el = {
    chat: $('chat'), hero: $('hero'), messages: $('messages'), form: $('form'),
    input: $('input'), send: $('send'), stop: $('stop'), hint: $('hint'),
    modelLabel: $('modelLabel'), chipDot: document.querySelector('.chip-dot'),
    drawer: $('drawer'), scrim: $('scrim'), sessions: $('sessions'),
    settings: $('settings'), diag: $('diag'), modelList: $('modelList'),
    fBase: $('fBase'), fKey: $('fKey'), fModel: $('fModel'), fSystem: $('fSystem'),
    toast: $('toast'),
  };

  /** Настройки из ссылки вида #s=<base64 json>.
   *  Позволяет не вводить адрес с ключом руками: start.sh печатает такую ссылку. */
  function readHashConfig() {
    const m = location.hash.match(/[#&]s=([A-Za-z0-9_-]+)/);
    if (!m) return null;
    try {
      const b64 = m[1].replace(/-/g, '+').replace(/_/g, '/');
      const pad = b64 + '='.repeat((4 - (b64.length % 4)) % 4);
      const conf = JSON.parse(decodeURIComponent(escape(atob(pad))));
      if (!conf || typeof conf !== 'object' || !conf.base) return null;
      return {
        base: String(conf.base),
        key: String(conf.key || ''),
        model: String(conf.model || DEFAULT_CFG.model),
      };
    } catch { return null; }
  }

  const state = {
    cfg: loadCfg(),
    sessions: loadSessions(),
    activeId: localStorage.getItem(LS.active) || null,
    abort: null,
    busy: false,
  };

  /* ── Хранилище ─────────────────────────────────────── */
  function loadCfg() {
    try {
      return Object.assign({}, DEFAULT_CFG, JSON.parse(localStorage.getItem(LS.cfg) || '{}'));
    } catch { return { ...DEFAULT_CFG }; }
  }
  function saveCfg() { localStorage.setItem(LS.cfg, JSON.stringify(state.cfg)); }

  function loadSessions() {
    try {
      const raw = JSON.parse(localStorage.getItem(LS.sessions) || '[]');
      return Array.isArray(raw) ? raw : [];
    } catch { return []; }
  }
  function saveSessions() {
    localStorage.setItem(LS.sessions, JSON.stringify(state.sessions));
    localStorage.setItem(LS.active, state.activeId || '');
  }

  const uid = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 7);

  function activeSession() {
    return state.sessions.find((s) => s.id === state.activeId) || null;
  }

  function newSession() {
    const s = { id: uid(), title: '', messages: [], createdAt: Date.now() };
    state.sessions.unshift(s);
    state.activeId = s.id;
    saveSessions();
    render();
    renderSessions();
    el.input.focus();
    return s;
  }

  /* ── Утилиты ───────────────────────────────────────── */
  function toast(text, ms = 2200) {
    el.toast.textContent = text;
    el.toast.hidden = false;
    clearTimeout(toast._t);
    toast._t = setTimeout(() => { el.toast.hidden = true; }, ms);
  }

  function escapeHtml(s) {
    return s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  }

  /** Безопасный mini-markdown: построчный разбор блоков + инлайн-разметка.
   *  Всё экранируется до разбора, поэтому HTML из модели не исполняется. */
  function renderInline(s) {
    return s
      .replace(/`([^`\n]+)`/g, '<code>$1</code>')
      .replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>')
      .replace(/(^|[\s(])\*([^*\n]+)\*/g, '$1<em>$2</em>')
      .replace(/\[([^\]\n]+)\]\((https?:\/\/[^)\s]+)\)/g,
        '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>')
      .replace(/(^|[\s(])(https?:\/\/[^\s<)]+)/g,
        '$1<a href="$2" target="_blank" rel="noopener noreferrer">$2</a>');
  }

  const isTableSep = (s) => /^\|?[\s:|-]+\|[\s:|-]*$/.test(s) && s.includes('-');

  function renderMarkdown(src) {
    const codes = [];
    let text = src.replace(/```[^\n]*\n?([\s\S]*?)```/g, (_, code) => {
      codes.push(escapeHtml(code.replace(/\n$/, '')));   // код экранируем сразу
      return '\u0000C' + (codes.length - 1) + '\u0000';
    });

    text = escapeHtml(text);
    const lines = text.split('\n');
    const out = [];
    let i = 0;

    const flushParagraph = (buf) => {
      if (!buf.length) return;
      out.push('<p>' + buf.map((l) => renderInline(l)).join('<br>') + '</p>');
      buf.length = 0;
    };

    let para = [];
    while (i < lines.length) {
      const raw = lines[i];
      const t = raw.trim();

      // блок кода
      const codeRef = t.match(/^\u0000C(\d+)\u0000$/);
      if (codeRef) {
        flushParagraph(para);
        out.push('<pre><code>' + codes[+codeRef[1]] + '</code></pre>');
        i++; continue;
      }

      if (!t) { flushParagraph(para); i++; continue; }

      // заголовок
      const h = t.match(/^#{1,6}\s+(.+)$/);
      if (h) { flushParagraph(para); out.push('<h3>' + renderInline(h[1]) + '</h3>'); i++; continue; }

      // горизонтальная линия
      if (/^(-{3,}|\*{3,}|_{3,})$/.test(t)) { flushParagraph(para); out.push('<hr>'); i++; continue; }

      // таблица
      if (/^\|.*\|$/.test(t) && i + 1 < lines.length && isTableSep(lines[i + 1].trim())) {
        flushParagraph(para);
        const cells = (l) => l.trim().replace(/^\||\|$/g, '').split('|').map((c) => renderInline(c.trim()));
        const head = cells(t);
        i += 2;
        const rows = [];
        while (i < lines.length && /^\|.*\|$/.test(lines[i].trim())) { rows.push(cells(lines[i])); i++; }
        out.push(
          '<table><thead><tr>' + head.map((c) => '<th>' + c + '</th>').join('') + '</tr></thead><tbody>' +
          rows.map((r) => '<tr>' + r.map((c) => '<td>' + c + '</td>').join('') + '</tr>').join('') +
          '</tbody></table>'
        );
        continue;
      }

      // цитата
      if (/^&gt;\s?/.test(t)) {
        flushParagraph(para);
        const q = [];
        while (i < lines.length && /^\s*&gt;\s?/.test(lines[i])) {
          q.push(lines[i].replace(/^\s*&gt;\s?/, ''));
          i++;
        }
        out.push('<blockquote>' + q.map((l) => renderInline(l)).join('<br>') + '</blockquote>');
        continue;
      }

      // список (маркированный или нумерованный)
      const li = t.match(/^(?:[-*•]|\d+[.)])\s+(.+)$/);
      if (li) {
        flushParagraph(para);
        const ordered = /^\d/.test(t);
        const items = [];
        while (i < lines.length) {
          const m = lines[i].trim().match(/^(?:[-*•]|\d+[.)])\s+(.+)$/);
          if (!m) break;
          items.push('<li>' + renderInline(m[1]) + '</li>');
          i++;
        }
        out.push((ordered ? '<ol>' : '<ul>') + items.join('') + (ordered ? '</ol>' : '</ul>'));
        continue;
      }

      para.push(t);
      i++;
    }
    flushParagraph(para);
    return out.join('');
  }

  const timeStr = (ts) => new Date(ts).toLocaleTimeString('ru-RU', { hour: '2-digit', minute: '2-digit' });

  function baseOk() {
    const b = (state.cfg.base || '').trim();
    return /^https?:\/\//i.test(b);
  }

  function setConnState() {
    const ok = !!(state.cfg.key && baseOk());
    el.chipDot.classList.toggle('off', !ok);
    el.modelLabel.textContent = state.cfg.model || 'модель';
  }

  /* ── Прорисовка ────────────────────────────────────── */
  function render() {
    const s = activeSession();
    el.messages.innerHTML = '';
    const msgs = s ? s.messages : [];
    el.hero.classList.toggle('hide', msgs.length > 0);

    for (const m of msgs) el.messages.appendChild(bubbleEl(m));

    if (msgs.length) el.hint.textContent = state.busy ? 'Генерация…' : 'Ключ хранится только на этом устройстве';
    el.chat.scrollTop = el.chat.scrollHeight;
    updateSendState();
  }

  function bubbleEl(m) {
    const wrap = document.createElement('div');
    wrap.className = 'msg ' + (m.role === 'user' ? 'user' : 'assistant');
    wrap.dataset.id = m.id;

    const b = document.createElement('div');
    b.className = 'bubble ' + (m.role === 'user' ? '' : 'md') + (m.error ? ' error' : '');
    if (m.role === 'user') b.textContent = m.content;
    else b.innerHTML = renderMarkdown(m.content || '');
    wrap.appendChild(b);

    if (m.role === 'assistant' && m.content) {
      const actions = document.createElement('div');
      actions.className = 'msg-actions';
      const copy = document.createElement('button');
      copy.innerHTML = '<svg viewBox="0 0 24 24"><rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15V5a2 2 0 0 1 2-2h10"/></svg> копировать';
      copy.onclick = () => {
        navigator.clipboard?.writeText(m.content).then(
          () => toast('Скопировано'),
          () => toast('Не удалось скопировать')
        );
      };
      actions.appendChild(copy);
      if (m.model) {
        const meta = document.createElement('span');
        meta.className = 'msg-meta';
        meta.textContent = m.model;
        actions.appendChild(meta);
      }
      wrap.appendChild(actions);
    }
    return wrap;
  }

  function renderSessions() {
    el.sessions.innerHTML = '';
    if (!state.sessions.length) {
      const empty = document.createElement('div');
      empty.className = 'ver';
      empty.style.padding = '10px';
      empty.textContent = 'Пока нет чатов';
      el.sessions.appendChild(empty);
      return;
    }
    for (const s of state.sessions) {
      const row = document.createElement('div');
      row.className = 'session' + (s.id === state.activeId ? ' active' : '');

      const title = document.createElement('button');
      title.className = 'session-title';
      title.textContent = s.title || 'Новый чат';
      title.onclick = () => {
        state.activeId = s.id;
        saveSessions(); render(); renderSessions(); closeDrawer();
      };
      row.appendChild(title);

      const del = document.createElement('button');
      del.className = 'session-del';
      del.setAttribute('aria-label', 'Удалить чат');
      del.innerHTML = '<svg viewBox="0 0 24 24"><path d="M4 7h16M9 7V5h6v2M6 7l1 13h10l1-13"/></svg>';
      del.onclick = (e) => {
        e.stopPropagation();
        state.sessions = state.sessions.filter((x) => x.id !== s.id);
        if (state.activeId === s.id) state.activeId = state.sessions[0]?.id || null;
        saveSessions(); render(); renderSessions();
      };
      row.appendChild(del);
      el.sessions.appendChild(row);
    }
  }

  function updateSendState() {
    const has = el.input.value.trim().length > 0;
    el.send.disabled = !has || state.busy;
    el.send.hidden = state.busy;
    el.stop.hidden = !state.busy;
  }

  /* ── Отправка ──────────────────────────────────────── */
  function buildPayload(messages) {
    const out = [];
    if (state.cfg.system?.trim()) out.push({ role: 'system', content: state.cfg.system.trim() });
    for (const m of messages) {
      if (m.error) continue;
      if (!m.content) continue;              // не отправляем пустые (в т.ч. текущий ответ)
      out.push({ role: m.role, content: m.content });
    }
    return {
      model: state.cfg.model,
      messages: out,
      stream: true,
      temperature: 0.7,
    };
  }

  async function send(text) {
    if (state.busy) return;
    if (!state.cfg.key) { openSettings(); toast('Сначала вставь API-ключ'); return; }
    if (!baseOk()) { openSettings(); toast('Проверь Base URL'); return; }
    if (!state.cfg.model) { openSettings(); toast('Укажи модель'); return; }

    let s = activeSession() || newSession();

    s.messages.push({ id: uid(), role: 'user', content: text, ts: Date.now() });
    if (!s.title) s.title = text.slice(0, 42).replace(/\s+/g, ' ');
    saveSessions();

    const reply = { id: uid(), role: 'assistant', content: '', model: state.cfg.model, ts: Date.now() };
    s.messages.push(reply);
    render(); renderSessions();

    state.busy = true;
    updateSendState();

    const node = el.messages.querySelector(`[data-id="${reply.id}"] .bubble`);
    if (node) node.innerHTML = '<span class="typing"><i></i><i></i><i></i></span>';
    el.chat.scrollTop = el.chat.scrollHeight;

    const ctrl = new AbortController();
    state.abort = ctrl;

    let raf = 0;
    const paint = () => {
      if (raf) return;
      raf = requestAnimationFrame(() => {
        raf = 0;
        if (!node) return;
        node.classList.add('caret');
        node.innerHTML = renderMarkdown(reply.content);
        const nearBottom = el.chat.scrollHeight - el.chat.scrollTop - el.chat.clientHeight < 160;
        if (nearBottom) el.chat.scrollTop = el.chat.scrollHeight;
      });
    };

    try {
      await streamChat(buildPayload(s.messages.filter((m) => !m.error)), (delta) => {
        reply.content += delta;
        paint();
      }, ctrl.signal);

      if (!reply.content) {
        reply.content = '(пустой ответ)';
      }
    } catch (err) {
      if (err?.name === 'AbortError') {
        reply.content = reply.content || '(остановлено)';
      } else {
        reply.error = true;
        const msg = err?.message || String(err);
        reply.content = explainError(msg);
      }
    } finally {
      state.abort = null;
      state.busy = false;
      if (node) node.classList.remove('caret');
      saveSessions();
      render();
      renderSessions();
    }
  }

  function explainError(msg) {
    const m = msg.toLowerCase();
    if (m.includes('failed to fetch') || m.includes('networkerror') || m.includes('load failed')) {
      return 'Не удалось соединиться со шлюзом.\n\nВозможные причины: неверный Base URL, шлюз блокирует запросы из браузера (CORS) или сеть недоступна. Проверь адрес на экране настроек и нажми «Проверить OpenAI-роут».';
    }
    if (m.includes('401') || m.includes('unauthorized') || m.includes('invalid api key')) {
      return '401 — шлюз не принял запрос.\n\n' +
        'Но чат ходит прямо из браузера, поэтому 401 бывает по трём разным причинам:\n\n' +
        '1. Ключ реально неверный или отозван.\n' +
        '2. Шлюз требует заголовок, который браузер не может отправить (Cloudflare/anti-bot) ' +
        '— тогда curl работает, а браузер нет.\n' +
        '3. Шлюз не пускает запросы без browser-подписи и отвечает 401 вместо CORS-ошибки.\n\n' +
        'Открой настройки → «Диагностика 401»: она покажет, что именно ответил сервер.';
    }
    if (m.includes('403')) return '403 — доступ запрещён. Возможен запрет по региону или группе аккаунта.';
    if (m.includes('404')) return '404 — путь не найден.\n\nСкорее всего, в Base URL лишний или недостающий сегмент. Для agentrouter нужен `https://agentrouter.org/v1`.';
    if (m.includes('429')) return '429 — слишком много запросов или закончилась квота на этот период.';
    if (m.includes('402')) return '402 — бюджет/квота аккаунта исчерпаны.';
    if (m.includes('503')) return '503 — нет доступных каналов для этой модели.\n\nМодель могла уйти с линии или имя написано неточно. Проверь список моделей.';
    return msg;
  }

  /** Потоковый разбор SSE от OpenAI-совместимого /chat/completions. */
  async function streamChat(payload, onDelta, signal) {
    const url = state.cfg.base.replace(/\/+$/, '') + '/chat/completions';
    const res = await fetch(url, {
      method: 'POST',
      signal,
      headers: {
        'Content-Type': 'application/json',
        Authorization: 'Bearer ' + state.cfg.key.trim(),
      },
      body: JSON.stringify(payload),
    });

    if (!res.ok) {
      let detail = '';
      try {
        const t = await res.text();
        try { const j = JSON.parse(t); detail = j?.error?.message || j?.message || t; }
        catch { detail = t; }
      } catch {}
      throw new Error(`${res.status} ${detail}`.trim().slice(0, 800));
    }

    const ctype = res.headers.get('content-type') || '';
    if (!res.body || ctype.includes('application/json')) {
      // шлюз проигнорировал stream:true
      const j = await res.json();
      const txt = j?.choices?.[0]?.message?.content ?? j?.choices?.[0]?.text ?? '';
      if (txt) onDelta(txt);
      return;
    }

    const reader = res.body.getReader();
    const dec = new TextDecoder();
    let buf = '';

    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      buf += dec.decode(value, { stream: true });

      const parts = buf.split(/\n\n/);
      buf = parts.pop() || '';

      for (const part of parts) {
        for (const line of part.split('\n')) {
          const t = line.trim();
          if (!t.startsWith('data:')) continue;
          const data = t.slice(5).trim();
          if (!data || data === '[DONE]') continue;
          let j;
          try { j = JSON.parse(data); } catch { continue; }

          const choice = j?.choices?.[0];
          const delta = choice?.delta?.content ?? choice?.delta?.reasoning_content ?? choice?.message?.content ?? choice?.text;
          if (typeof delta === 'string' && delta) onDelta(delta);
          if (j?.error) throw new Error(j.error.message || JSON.stringify(j.error));
        }
      }
    }
  }

  /* ── Проверки подключения ──────────────────────────── */
  function showDiag(lines) {
    el.diag.hidden = false;
    el.diag.innerHTML = lines
      .map((l) => `<span class="${l.kind || ''}">${escapeHtml(l.text)}</span>`)
      .join('\n');
  }

  async function probeOpenAI() {
    const base = el.fBase.value.trim().replace(/\/+$/, '');
    const key = el.fKey.value.trim();
    const model = el.fModel.value.trim();
    if (!/^https?:\/\//i.test(base)) { showDiag([{ kind: 'err', text: '✗ Base URL должен начинаться с http:// или https://' }]); return; }
    if (!key) { showDiag([{ kind: 'err', text: '✗ Нет ключа' }]); return; }

    showDiag([{ text: '→ ' + base + '/chat/completions  (' + (model || 'без модели') + ')' }]);
    const t0 = performance.now();
    try {
      const r = await fetch(base + '/chat/completions', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + key },
        body: JSON.stringify({
          model,
          messages: [{ role: 'user', content: 'Reply with the single word: OK' }],
          max_tokens: 16,
          stream: false,
        }),
      });
      const ms = Math.round(performance.now() - t0);
      const txt = await r.text();
      let body = txt;
      let answer = '';
      try {
        const j = JSON.parse(txt);
        answer = j?.choices?.[0]?.message?.content?.trim() || '';
        body = JSON.stringify(j, null, 1).slice(0, 500);
      } catch { body = txt.slice(0, 500); }

      if (r.ok) {
        showDiag([
          { kind: 'ok', text: `✓ HTTP ${r.status} за ${ms} мс` },
          { kind: answer ? 'ok' : 'warn', text: answer ? `✓ ответ модели: ${answer}` : '⚠ ответ пустой (модель отозвалась, но без текста)' },
          { text: '' },
          { text: 'OpenAI-роут работает. Чат будет работать.' },
        ]);
      } else {
        showDiag([
          { kind: 'err', text: `✗ HTTP ${r.status} за ${ms} мс` },
          { text: body },
          { text: '' },
          { kind: 'warn', text: hintForStatus(r.status) },
        ]);
      }
    } catch (e) {
      showDiag([
        { kind: 'err', text: '✗ Соединение не установлено' },
        { text: String(e?.message || e) },
        { text: '' },
        { kind: 'warn', text: 'Если это CORS — шлюз не разрешает запросы из браузера. Тогда нужен серверный прокси (следующий этап).' },
      ]);
    }
  }

  function hintForStatus(code) {
    if (code === 401) return 'Ключ не принят. Скопируй токен заново из консоли.';
    if (code === 403) return 'Запрет доступа: регион или группа аккаунта.';
    if (code === 404) return 'Путь не найден — проверь Base URL (для agentrouter нужен /v1).';
    if (code === 429) return 'Лимит запросов или квоты.';
    if (code === 503) return 'Нет каналов под эту модель — проверь имя или выбери другую.';
    return 'Смотри текст ошибки выше.';
  }

  /** Нативный Gemini-роут, которым пользуется agy.
   *  Именно его проверяет agentrouter для клиента Antigravity. */
  async function probeGemini() {
    // корень шлюза: убираем /v1
    const base = el.fBase.value.trim().replace(/\/+$/, '').replace(/\/v1$/, '');
    const key = el.fKey.value.trim();
    const model = (el.fModel.value.trim() || 'gemini-3.8-flash').replace(/\s*\(.*\)$/, '');
    if (!/^https?:\/\//i.test(base)) { showDiag([{ kind: 'err', text: '✗ Base URL должен начинаться с http:// или https://' }]); return; }
    if (!key) { showDiag([{ kind: 'err', text: '✗ Нет ключа' }]); return; }

    const url = `${base}/v1beta/models/${encodeURIComponent(model)}:generateContent`;
    showDiag([{ text: '→ ' + url }, { text: '  заголовок: x-goog-api-key' }]);

    const t0 = performance.now();
    try {
      const r = await fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key },
        body: JSON.stringify({ contents: [{ parts: [{ text: 'Reply with the single word: OK' }] }] }),
      });
      const ms = Math.round(performance.now() - t0);
      const txt = await r.text();
      let answer = '';
      let body = txt.slice(0, 500);
      try {
        const j = JSON.parse(txt);
        answer = j?.candidates?.[0]?.content?.parts?.map((p) => p.text).join('').trim() || '';
        body = JSON.stringify(j, null, 1).slice(0, 500);
      } catch {}

      if (r.ok && answer) {
        showDiag([
          { kind: 'ok', text: `✓ HTTP ${r.status} за ${ms} мс` },
          { kind: 'ok', text: `✓ Gemini-ответ: ${answer}` },
          { text: '' },
          { kind: 'ok', text: 'Нативный Gemini-роут работает — значит agy сможет подключиться к этому шлюзу напрямую.' },
        ]);
      } else if (r.ok) {
        showDiag([
          { kind: 'warn', text: `⚠ HTTP ${r.status}, но ответ пустой` },
          { text: body },
        ]);
      } else {
        showDiag([
          { kind: 'err', text: `✗ HTTP ${r.status} за ${ms} мс` },
          { text: body },
          { text: '' },
          { kind: 'warn', text: hintForStatus(r.status) + ' Если 404 — шлюз не отдаёт Gemini-протокол, и для agy понадобится шим-прокси.' },
        ]);
      }
    } catch (e) {
      showDiag([
        { kind: 'err', text: '✗ Соединение не установлено' },
        { text: String(e?.message || e) },
        { text: '' },
        { kind: 'warn', text: 'Частая причина — CORS: браузер не пускает запрос с этим заголовком. Из curl тот же запрос может работать.' },
      ]);
    }
  }

  /** Углублённая диагностика 401: смотрим тело ответа, заголовки CORS
   *  и повторяем запрос без ключа — это разделяет «ключ плохой» и
   *  «шлюз блокирует браузер». */
  async function diagnose401() {
    const base = (el.fBase.value.trim() || '').replace(/\/+$/, '');
    const key = el.fKey.value.trim();
    const model = el.fModel.value.trim();
    const lines = [];

    if (!/^https?:\/\//i.test(base)) { showDiag([{ kind: 'err', text: '✗ Base URL должен начинаться с http(s)://' }]); return; }
    lines.push({ text: 'Base URL: ' + base });
    lines.push({ text: 'Ключ: ' + (key ? key.slice(0, 7) + '…' + key.slice(-4) + ' (' + key.length + ' симв.)' : 'не задан') });
    lines.push({ text: '' });

    const call = async (withKey, path = '/chat/completions', body = null) => {
      const headers = { 'Content-Type': 'application/json' };
      if (withKey) headers.Authorization = 'Bearer ' + key;
      const res = await fetch(base + path, {
        method: body ? 'POST' : 'GET',
        headers,
        body: body ? JSON.stringify(body) : undefined,
      });
      const text = await res.text();
      return { res, text };
    };

    // шаг 1: с ключом
    try {
      const { res, text } = await call(true, '/chat/completions', {
        model, messages: [{ role: 'user', content: 'ping' }], max_tokens: 8,
      });
      lines.push({
        kind: res.ok ? 'ok' : 'err',
        text: `1) с ключом → HTTP ${res.status}` + (res.ok ? ' ✓' : ''),
      });
      if (!res.ok) lines.push({ text: '   тело: ' + text.slice(0, 300) });
      lines.push({
        text: '   CORS: ' + (res.headers.get('access-control-allow-origin') || 'заголовка нет'),
      });
      lines.push({ text: '   server: ' + (res.headers.get('server') || '—') });
    } catch (e) {
      lines.push({ kind: 'err', text: '1) с ключом → запрос не ушёл: ' + (e.message || e) });
      lines.push({ kind: 'warn', text: '   Это CORS/сеть: браузер не получил ответа вообще.' });
    }

    // шаг 2: без ключа — отличаем «нет авторизации» от «ключ плохой»
    lines.push({ text: '' });
    try {
      const { res, text } = await call(false, '/chat/completions', {
        model, messages: [{ role: 'user', content: 'ping' }], max_tokens: 8,
      });
      const same = res.status === 401;
      lines.push({
        kind: same ? 'warn' : 'ok',
        text: `2) без ключа → HTTP ${res.status}`,
      });
      if (!same) lines.push({ text: '   тело: ' + text.slice(0, 200) });
      lines.push({
        text: same
          ? '   Одинаковый 401 с ключом и без → шлюз не читает наш заголовок Authorization. Дело не в ключе.'
          : '   Ответ отличается → ключ доходит, проблема именно в самом ключе или его правах.',
      });
    } catch (e) {
      lines.push({ kind: 'err', text: '2) без ключа → запрос не ушёл: ' + (e.message || e) });
    }

    // шаг 3: OPTIONS-префлайт
    lines.push({ text: '' });
    try {
      await fetch(base + '/chat/completions', {
        method: 'OPTIONS',
        headers: { 'Access-Control-Request-Method': 'POST', 'Access-Control-Request-Headers': 'authorization,content-type' },
      });
      lines.push({ text: '3) preflight OPTIONS выполнен' });
    } catch (e) {
      lines.push({ kind: 'warn', text: '3) preflight не удался: ' + (e.message || e) });
    }

    lines.push({ text: '' });
    lines.push({
      kind: 'warn',
      text: 'Если шаг 1 не даёт ответа, а curl с тем же ключом работает — ' +
        'шлюз не поддерживает браузерные запросы. Лечится только серверным прокси.',
    });

    showDiag(lines);
  }

  const KNOWN_MODELS = ['gpt-6.2-astra', 'gpt-6.2-sol', 'claude-opus-5', 'gemini-3.8-flash'];

  function paintModels(ids, note) {
    el.modelList.hidden = false;
    el.modelList.innerHTML = '';
    if (note) {
      const n = document.createElement('div');
      n.className = 'models-note';
      n.textContent = note;
      el.modelList.appendChild(n);
    }
    for (const id of ids) {
      const b = document.createElement('button');
      b.textContent = id;
      if (id === el.fModel.value.trim()) b.classList.add('sel');
      b.onclick = () => { el.fModel.value = id; el.modelList.hidden = true; };
      el.modelList.appendChild(b);
    }
  }

  async function loadModels() {
    const base = el.fBase.value.trim().replace(/\/+$/, '');
    const key = el.fKey.value.trim();
    if (!/^https?:\/\//i.test(base) || !key) { toast('Сначала Base URL и ключ'); loadModelsFallback(); return; }
    el.modelList.hidden = false;
    el.modelList.innerHTML = '<div class="models-note">запрашиваю список…</div>';
    try {
      const r = await fetch(base + '/models', { headers: { Authorization: 'Bearer ' + key } });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      const j = await r.json();
      const ids = (j?.data || j?.models || []).map((m) => m.id || m.name).filter(Boolean);
      if (!ids.length) throw new Error('список пуст');
      paintModels(ids.sort());
    } catch (e) {
      const why = String(e.message || e);
      // agentrouter часто не отдаёт список по правам — тогда показываем известные
      paintModels(KNOWN_MODELS,
        'шлюз не отдал список (' + why + ') — известные модели ниже, можно вписать свою');
    }
  }

  /** Когда ключа ещё нет: показать, что вообще бывает. */
  function loadModelsFallback() {
    paintModels(KNOWN_MODELS, 'это частые модели agentrouter — точный список появится после ввода ключа');
  }

  /* ── UI ────────────────────────────────────────────── */
  function openDrawer() {
    el.drawer.classList.add('open'); el.drawer.setAttribute('aria-hidden', 'false');
    el.scrim.hidden = false; renderSessions();
  }
  function closeDrawer() {
    el.drawer.classList.remove('open'); el.drawer.setAttribute('aria-hidden', 'true');
    el.scrim.hidden = true;
  }
  function openSettings() {
    el.fBase.value = state.cfg.base;
    el.fKey.value = state.cfg.key;
    el.fModel.value = state.cfg.model;
    el.fSystem.value = state.cfg.system || '';
    el.settings.classList.add('open');
    el.settings.setAttribute('aria-hidden', 'false');
    el.scrim.hidden = false;
    el.diag.hidden = true;
    el.modelList.hidden = true;
    $('notice401').hidden = !had401();
  }
  function closeSettings() {
    el.settings.classList.remove('open');
    el.settings.setAttribute('aria-hidden', 'true');
    if (!el.drawer.classList.contains('open')) el.scrim.hidden = true;
  }
  const had401 = () => state.sessions.some((s) => s.messages.some((m) => String(m.content || '').startsWith('401')));

  function saveSettings() {
    state.cfg = {
      base: el.fBase.value.trim() || DEFAULT_CFG.base,
      key: el.fKey.value.trim(),
      model: el.fModel.value.trim() || DEFAULT_CFG.model,
      system: el.fSystem.value.trim(),
    };
    saveCfg(); setConnState(); closeSettings();
    toast(state.cfg.key ? 'Настройки сохранены' : 'Ключ не указан');
  }

  function autosize() {
    el.input.style.height = 'auto';
    el.input.style.height = Math.min(el.input.scrollHeight, 132) + 'px';
  }

  el.input.addEventListener('input', () => { autosize(); updateSendState(); });
  el.input.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && !e.shiftKey && window.matchMedia('(min-width: 700px)').matches) {
      e.preventDefault();
      el.form.requestSubmit();
    }
  });

  el.form.addEventListener('submit', (e) => {
    e.preventDefault();
    const text = el.input.value.trim();
    if (!text) return;
    el.input.value = ''; autosize();
    send(text);
  });

  el.stop.onclick = () => { state.abort?.abort(); };

  $('btnMenu').onclick = openDrawer;
  $('btnCloseDrawer').onclick = closeDrawer;
  $('btnNew').onclick = () => { closeDrawer(); newSession(); };
  $('btnNewFromDrawer').onclick = () => { closeDrawer(); newSession(); };
  $('btnSettings').onclick = openSettings;
  $('btnModel').onclick = openSettings;
  $('btnCloseSettings').onclick = closeSettings;
  $('btnSave').onclick = saveSettings;
  $('btnModels').onclick = loadModels;
  $('btnProbeOpenAI').onclick = probeOpenAI;
  $('btnProbeGemini').onclick = probeGemini;
  $('btnDiag401').onclick = diagnose401;
  $('btnEye').onclick = () => {
    const p = el.fKey.type === 'password';
    el.fKey.type = p ? 'text' : 'password';
    $('btnEye').textContent = p ? 'скрыть' : 'показать';
  };
  el.scrim.onclick = () => { closeDrawer(); closeSettings(); };

  $('chips').addEventListener('click', (e) => {
    const b = e.target.closest('.chip');
    if (!b) return;
    el.input.value = b.dataset.prompt || '';
    autosize();
    updateSendState();
    el.input.focus();
    el.input.setSelectionRange(el.input.value.length, el.input.value.length);
  });

  // PWA: установка
  const isIOS = /iP(hone|ad|od)/.test(navigator.platform || '') ||
    (navigator.userAgent.includes('Mac') && 'ontouchend' in document);
  const standalone = window.navigator.standalone === true ||
    window.matchMedia('(display-mode: standalone)').matches;
  if (isIOS && !standalone) $('btnInstall').hidden = false;

  let installEvent = null;
  window.addEventListener('beforeinstallprompt', (e) => {
    e.preventDefault(); installEvent = e;
    $('btnInstall').hidden = false;
  });
  $('btnInstall').onclick = async () => {
    if (installEvent) {
      installEvent.prompt(); installEvent = null; $('btnInstall').hidden = true;
      return;
    }
    toast('В Safari нажми «Поделиться» → «На экран Домой»', 4200);
  };

  // service worker (офлайн-оболочка)
  if ('serviceWorker' in navigator && location.protocol.startsWith('http')) {
    window.addEventListener('load', () => {
      navigator.serviceWorker.register('./sw.js').catch(() => {});
    });
  }

  /* ── Мобильная клавиатура (iOS/Android) ────────────── */
  const vv = window.visualViewport;
  if (vv) {
    const fit = () => {
      document.documentElement.style.setProperty('--vvh', vv.height + 'px');
      const nearBottom = el.chat.scrollHeight - el.chat.scrollTop - el.chat.clientHeight < 200;
      if (nearBottom) el.chat.scrollTop = el.chat.scrollHeight;
    };
    vv.addEventListener('resize', fit);
    vv.addEventListener('scroll', fit);
    fit();
  }

  /* ── Старт ─────────────────────────────────────────── */
  const hashCfg = readHashConfig();
  if (hashCfg) {
    state.cfg = Object.assign({}, state.cfg, hashCfg);
    saveCfg();
    // убираем ключ из адресной строки и истории
    history.replaceState(null, '', location.pathname + location.search);
    setTimeout(() => toast('Настройки получены по ссылке', 2600), 300);
  }

  setConnState();
  if (!state.activeId && state.sessions.length) state.activeId = state.sessions[0].id;
  render();
  renderSessions();
  autosize();

  if (!state.cfg.key && !hashCfg) {
    setTimeout(() => {
      openSettings();
      toast('Вставь ключ agentrouter, чтобы начать');
    }, 500);
  }
})();
