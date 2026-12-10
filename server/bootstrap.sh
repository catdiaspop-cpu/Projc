#!/usr/bin/env bash
# Подъём моста без единого ручного действия в терминале.
#
# Порядок важен и раньше был сломан: скрипт начинал с установки agy на
# 100 МБ и при первой же сетевой ошибке выходил (die). Мост не стартовал
# никогда, порт 8080 пустовал, а GitHub на нём отдавал свою заглушку —
# приложение честно писало «не мост».
#
# Теперь наоборот: сначала поднимаем мост (это главное), а агенты доставляем
# опционально и никогда из-за них не выходим.
set -uo pipefail

cd "$(dirname "$0")" || exit 1
ROOT="$(cd .. && pwd)"
LOG="$PWD/bootstrap.log"
BRIDGE_LOG="$PWD/bridge.log"

say() { printf '\n\033[1;36m%s\033[0m\n' "$*" | tee -a "$LOG"; }
ok()  { printf '\033[1;32m✓\033[0m %s\n' "$*" | tee -a "$LOG"; }
warn() { printf '\033[1;33m!\033[0m %s\n' "$*" | tee -a "$LOG"; }
note() { printf '  %s\n' "$*" >> "$LOG"; }

: > "$LOG"
say "Подъём моста: $(date -u +%H:%M:%SZ)"

# Короткий таймаут: недоступная сеть не должна вешать старт.
NET_TIME=(curl -fsSL --connect-timeout 8 --max-time 90)

# ── 1. зависимости моста ────────────────────────────────────
if [ ! -d node_modules ]; then
  if npm install --omit=dev --no-audit --no-fund >>"$LOG" 2>&1; then
    ok "зависимости моста готовы"
  else
    warn "npm install не удался — мост всё равно пробую поднять"
  fi
else
  ok "зависимости на месте"
fi

# ── 2. мост: главное, что должно работать ──────────────────
export PORT="${PORT:-8080}"
export AGY_CWD="${AGY_CWD:-$ROOT}"
export NODE_ENV=production
export PATH="$HOME/.local/bin:$HOME/.codex/bin:$PATH"

start_bridge() {
  if pgrep -f "node server.mjs" >/dev/null 2>&1; then
    ok "мост уже запущен"
    return 0
  fi
  say "Запускаю мост на :$PORT…"
  nohup node server.mjs >>"$BRIDGE_LOG" 2>&1 &
  for _ in $(seq 1 60); do
    if curl -fsS --max-time 2 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
      ok "мост отвечает на :$PORT"
      return 0
    fi
    sleep 0.5
  done
  warn "мост не ответил за 30 секунд"
  tail -30 "$BRIDGE_LOG" | tee -a "$LOG"
  return 1
}

start_bridge || warn "смотри $BRIDGE_LOG — здесь причина"

# ── 3. codex: поддерживаемый клиент шлюза (важно, но не блокирует) ──
if command -v codex >/dev/null 2>&1; then
  ok "codex: $(codex --version 2>/dev/null | head -1)"
else
  say "Ставлю codex CLI (фоном, старт моста не ждёт)…"
  (
    npm install -g @openai/codex >>"$LOG" 2>&1 \
      && { pkill -f "node server.mjs" >/dev/null 2>&1; sleep 1; start_bridge; }
  ) >>"$LOG" 2>&1 &
  warn "codex ставится в фоне — мост перезапустится сам, когда появится"
fi

# ── 4. agy: необязателен и больше не валит старт ────────────
if command -v agy >/dev/null 2>&1; then
  ok "agy: $(agy --version 2>/dev/null | head -1)"
else
  say "Ставлю agy (необязательно, фоном)…"
  (
    if "${NET_TIME[@]}" https://antigravity.google/cli/install.sh -o /tmp/agy-install.sh; then
      bash /tmp/agy-install.sh >>"$LOG" 2>&1 && echo "agy установлен" >>"$LOG"
    else
      echo "agy не скачался — работаем через codex" >>"$LOG"
    fi
  ) >>"$LOG" 2>&1 &
fi

mkdir -p "$HOME/.gemini/antigravity-cli"
[ -f "$HOME/.gemini/antigravity-cli/settings.json" ] || \
  printf '{\n  "modelProvider": "gemini"\n}\n' > "$HOME/.gemini/antigravity-cli/settings.json"

# ── 5. диагностика в лог: видно, что именно поднялось ──────
curl -fsS --max-time 5 "http://127.0.0.1:$PORT/health" 2>/dev/null \
  | node -e 'let s="";process.stdin.on("data",c=>s+=c).on("end",()=>{try{const j=JSON.parse(s);
    console.log("мост:",j.bridge,"| драйвер:",j.driver,"| codex:",j.codex,"| модель:",j.model);
    console.log("ключ шлюза:",j.configured?"есть":"нет — приложение пришлёт его само");
    console.log("владелец:",j.owner);}catch{console.log("health не разобрался")}})' \
  | tee -a "$LOG" || true

# ── 6. постоянный адрес ────────────────────────────────────
URL=""
PORT_DOMAIN="${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-app.github.dev}"
NAME="${CODESPACE_NAME:-${GITHUB_CODESPACE_NAME:-}}"
[ -n "$NAME" ] && URL="https://${NAME}-${PORT}.${PORT_DOMAIN}"

if [ -z "$URL" ]; then
  say "Не Codespaces: поднимаю временный туннель…"
  CF_BIN=".bin/cloudflared"
  if [ ! -x "$CF_BIN" ]; then
    mkdir -p .bin
    case "$(uname -m)" in aarch64|arm64) A=arm64 ;; *) A=amd64 ;; esac
    "${NET_TIME[@]}" "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$A" -o "$CF_BIN" \
      && chmod +x "$CF_BIN" || warn "cloudflared не скачался"
  fi
  if [ -x "$CF_BIN" ]; then
    nohup "$CF_BIN" tunnel --no-autoupdate --url "http://127.0.0.1:$PORT" > tunnel.log 2>&1 &
    for _ in $(seq 1 30); do
      URL="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' tunnel.log 2>/dev/null | head -1)"
      [ -n "$URL" ] && break
      sleep 1
    done
  fi
fi

if [ -n "$URL" ]; then
  printf '%s\n' "$URL" > bridge-url.txt
  printf '%s/v1\n' "$URL" > bridge-base.txt
  ok "адрес моста: $URL"
else
  warn "внешний адрес не поднялся — мост доступен только изнутри :$PORT"
fi

say "Готово. Дальше — приложение: «Проверить подключение» и чат."
