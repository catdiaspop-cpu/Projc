#!/usr/bin/env bash
# Подъём моста без единого ручного действия в терминале.
#
# Что делает:
#   1. ставит agy (если ещё нет)
#   2. поднимает мост на порту 8080
#   3. открывает постоянный адрес через Codespaces dev-туннель:
#      https://<имя-кодспейса>-8080.app.github.dev  — не меняется никогда
#   4. складывает адрес в server/bridge-url.txt
#
# Ключ здесь НЕ нужен: его вводит сайт через POST /api/config,
# он же запишется в server/.env и переживёт перезапуск.
set -uo pipefail

cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"

say() { printf '\n\033[1;36m%s\033[0m\n' "$*"; }
ok()  { printf '\033[1;32m✓\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

# ── 1. agy ──────────────────────────────────────────────────
if ! command -v agy >/dev/null 2>&1; then
  say "Ставлю Antigravity CLI (~100 МБ, минута)…"
  curl -fsSL https://antigravity.google/cli/install.sh | bash || die "не удалось поставить agy"
fi
export PATH="$HOME/.local/bin:$PATH"
ok "agy: $(agy --version 2>/dev/null | head -1)"

mkdir -p "$HOME/.gemini/antigravity-cli"
[ -f "$HOME/.gemini/antigravity-cli/settings.json" ] || \
  printf '{\n  "modelProvider": "gemini"\n}\n' > "$HOME/.gemini/antigravity-cli/settings.json"
ok "конфиг agy готов (режим API-ключа)"

# ── 2. codex (поддерживаемый клиент agentrouter) ────────────
# Без него мост уйдёт в passthrough и шлюз ответит 401.
if command -v codex >/dev/null 2>&1; then
  ok "codex: $(codex --version 2>/dev/null | head -1)"
else
  say "Ставлю codex CLI…"
  npm install -g @openai/codex >/dev/null 2>&1 \
    && ok "codex: $(codex --version 2>/dev/null | head -1)" \
    || printf '\033[1;33m!\033[0m codex не установился — мост уйдёт в passthrough (401)\n'
fi
export PATH="$HOME/.codex/bin:$PATH"

# ── 3. зависимости ─────────────────────────────────────────
[ -d node_modules ] || npm install --omit=dev --no-audit --no-fund >/dev/null 2>&1
ok "зависимости моста готовы"

# ── 4. мост ────────────────────────────────────────────────
export PORT="${PORT:-8080}"
export AGY_CWD="${AGY_CWD:-$ROOT}"

if pgrep -f "node server.mjs" >/dev/null 2>&1; then
  ok "мост уже запущен"
else
  say "Запускаю мост на :$PORT…"
  nohup node server.mjs > bridge.log 2>&1 &
  for _ in $(seq 1 40); do
    curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && break
    sleep 0.5
  done
  curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 || { tail -20 bridge.log; die "мост не поднялся"; }
  ok "мост отвечает"
fi

# короткая диагностика: видно, каким драйвером пойдут запросы
curl -fsS "http://127.0.0.1:$PORT/health" 2>/dev/null \
  | node -e 'let s="";process.stdin.on("data",c=>s+=c).on("end",()=>{try{const j=JSON.parse(s);console.log("драйвер:",j.driver,"| codex:",j.codex,"| модель:",j.model);console.log("ключ шлюза:",j.configured?"есть":"нет — приложение пришлёт его само");console.log("владелец:",j.owner)}catch{}})' \
  || true

# ── 5. постоянный адрес ────────────────────────────────────
# В Codespaces порт public-видимости уже проброшен на постоянный домен.
# Если работаем вне Codespaces, остаётся cloudflared — но там адрес временный.
URL=""
if [ -n "${CODESPACE_NAME:-}" ]; then
  DOMAIN="${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-app.github.dev}"
  URL="https://${CODESPACE_NAME}-${PORT}.${DOMAIN}"
elif [ -n "${GITHUB_CODESPACE_NAME:-}" ]; then
  URL="https://${GITHUB_CODESPACE_NAME}-${PORT}.app.github.dev"
fi

if [ -n "$URL" ]; then
  ok "постоянный адрес: $URL"
else
  say "Не Codespaces: поднимаю временный туннель…"
  CF_BIN=".bin/cloudflared"
  if [ ! -x "$CF_BIN" ]; then
    mkdir -p .bin
    case "$(uname -m)" in aarch64|arm64) A=arm64 ;; *) A=amd64 ;; esac
    curl -fsSL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$A" -o "$CF_BIN" || die "cloudflared не скачался"
    chmod +x "$CF_BIN"
  fi
  nohup "$CF_BIN" tunnel --no-autoupdate --url "http://127.0.0.1:$PORT" > tunnel.log 2>&1 &
  for _ in $(seq 1 60); do
    URL="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' tunnel.log 2>/dev/null | head -1)"
    [ -n "$URL" ] && break
    sleep 1
  done
  [ -n "$URL" ] || { tail -20 tunnel.log; die "туннель не поднялся"; }
  ok "временный адрес: $URL"
fi

printf '%s\n' "$URL" > bridge-url.txt
printf '%s/v1\n' "$URL" > bridge-base.txt

cat <<TXT

════════════════════════════════════════════════════════════
  МОСТ ГОТОВ. Дальше — только сайт, терминал больше не нужен.

  1. Открой на телефоне:
       https://catdiaspop-cpu.github.io/Projc/

  2. Шестерёнка → поле «Base URL» → вставь:
       $(cat bridge-base.txt)

  3. Туда же вставь свой ключ agentrouter и модель:
       gemini-4-neon

  4. Нажми «Сохранить», потом «OpenAI-роут».

  Ключ запомнится на сервере (server/.env) и переживёт перезапуск.
  При следующем старте Codespace мост поднимется сам.
════════════════════════════════════════════════════════════

TXT
