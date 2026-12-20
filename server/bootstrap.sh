#!/usr/bin/env bash
# Подъём моста. Порядок и таймауты здесь важнее содержания:
#   прошлая версия ставила зависимости ДО моста, и если npm зависал,
#   порт 8080 несколько минут отдавал заглушку GitHub (HTTP 200) —
#   приложение принимало её за мост и показывало «готово» слишком рано.
#   Теперь: мост → адрес → диагностика → и только потом тяжёлые вещи.
set -uo pipefail

cd "$(dirname "$0")" || exit 1
ROOT="$(cd .. && pwd)"
LOG="$PWD/bootstrap.log"
BRIDGE_LOG="$PWD/bridge.log"
PORT="${PORT:-8080}"

say() { printf '\n\033[1;36m%s\033[0m\n' "$*" | tee -a "$LOG"; }
ok()  { printf '\033[1;32m✓\033[0m %s\n' "$*" | tee -a "$LOG"; }
warn() { printf '\033[1;33m!\033[0m %s\n' "$*" | tee -a "$LOG"; }
note() { printf '  %s\n' "$*" >> "$LOG"; }

: > "$LOG"
say "Подъём моста: $(date -u +%H:%M:%SZ)"

# сетевые команды не должны висеть бесконечно
export npm_config_fetch_timeout=60000
export npm_config_fetch_retries=1

# ── 0. зависимости: без них мост не стартует, поэтому до старта ──
needs_install=0
[ -d node_modules ] || needs_install=1
[ -f node_modules/.bin/.package-lock.json ] || true

if [ "$needs_install" = "1" ]; then
  say "Ставлю зависимости моста (до 2 минут)…"
  if command -v timeout >/dev/null 2>&1; then
    timeout 150 npm install --omit=dev --no-audit --no-fund --prefer-offline >>"$LOG" 2>&1
  else
    npm install --omit=dev --no-audit --no-fund --prefer-offline >>"$LOG" 2>&1
  fi
  if [ -d node_modules ]; then ok "зависимости готовы"; else warn "зависимости не встали — пробую без них"; fi
else
  ok "зависимости на месте"
fi

# ── 1. мост: главное ────────────────────────────────────────
export AGY_CWD="${AGY_CWD:-$ROOT}"
export PATH="$HOME/.local/bin:$HOME/.codex/bin:$PATH"

bridge_ok() { curl -fsS --max-time 2 "http://127.0.0.1:$PORT/health" 2>/dev/null | grep -q 'agent-chat'; }

start_bridge() {
  if bridge_ok; then ok "мост уже отвечает на :$PORT"; return 0; fi
  pkill -f "node server.mjs" >/dev/null 2>&1
  sleep 1
  say "Запускаю мост на :$PORT…"
  nohup node server.mjs >>"$BRIDGE_LOG" 2>&1 &
  for _ in $(seq 1 60); do
    bridge_ok && { ok "мост отвечает на :$PORT"; return 0; }
    sleep 0.5
  done
  warn "мост не поднялся за 30 секунд"
  tail -40 "$BRIDGE_LOG" | tee -a "$LOG"
  return 1
}

start_bridge || warn "причина выше; приложение покажет её в «Диагностике»"

# ── 2. свой туннель: так делает и официальный codex ─────────
# Порт 8080 через прокси GitHub ненадёжен (заглушка 200 вместо моста),
# поэтому поднимаем собственный туннель изнутри и публикуем адрес.
CF_BIN=".bin/cloudflared"
URL=""

if [ ! -x "$CF_BIN" ]; then
  mkdir -p .bin
  case "$(uname -m)" in aarch64|arm64) A=arm64 ;; *) A=amd64 ;; esac
  curl -fsSL --connect-timeout 8 --max-time 120 \
    "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$A" \
    -o "$CF_BIN" && chmod +x "$CF_BIN" || { warn "cloudflared не скачался"; rm -f "$CF_BIN"; }
fi

if [ -x "$CF_BIN" ]; then
  pkill -f "cloudflared tunnel" >/dev/null 2>&1
  say "Поднимаю туннель…"
  nohup "$CF_BIN" tunnel --no-autoupdate --url "http://127.0.0.1:$PORT" > tunnel.log 2>&1 &
  for _ in $(seq 1 40); do
    URL="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' tunnel.log 2>/dev/null | head -1)"
    [ -n "$URL" ] && break
    sleep 1
  done
fi

# запасной вариант: прокси Codespaces (может отдавать заглушку)
if [ -z "$URL" ]; then
  NAME="${CODESPACE_NAME:-${GITHUB_CODESPACE_NAME:-}}"
  DOMAIN="${GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN:-app.github.dev}"
  [ -n "$NAME" ] && { URL="https://${NAME}-${PORT}.${DOMAIN}"; warn "туннель не поднялся, пробую адрес Codespaces"; }
fi

if [ -n "$URL" ]; then
  printf '%s\n' "$URL" > bridge-url.txt
  printf '%s/v1\n' "$URL" > bridge-base.txt
  ok "адрес моста: $URL"
  # сообщаем мосту, чтобы он опубликовал адрес в репозитории
  curl -fsS --max-time 8 -X POST "http://127.0.0.1:$PORT/api/endpoint" \
    -H 'content-type: application/json' \
    -d "{\"url\":\"$URL\"}" >/dev/null 2>&1 && ok "адрес передан мосту"
else
  warn "внешний адрес не поднялся — мост доступен только изнутри :$PORT"
fi

# ── 3. отчёт в лог сразу: дальше уже неважно, что не встанет ──
curl -fsS --max-time 5 "http://127.0.0.1:$PORT/health" 2>/dev/null \
  | node -e 'let s="";process.stdin.on("data",c=>s+=c).on("end",()=>{try{const j=JSON.parse(s);
    console.log("мост:",j.bridge,"| драйвер:",j.driver,"| codex:",j.codex,"| модель:",j.model);
    console.log("ключ шлюза:",j.configured?"есть":"нет");
    console.log("владелец:",j.owner);}catch{console.log("health не прочитался")}})' \
  | tee -a "$LOG" || true

# ── 4. codex: улучшает совместимость со шлюзом, но не блокирует ──
install_codex() {
  command -v codex >/dev/null 2>&1 && { echo "codex: $(codex --version 2>&1 | head -1)" >>"$LOG"; return 0; }
  echo "ставлю codex…" >>"$LOG"
  npm install -g @openai/codex >>"$LOG" 2>&1 || { echo "codex не встал — работаем через шлюз" >>"$LOG"; return 0; }
  # появился — перезапускаем мост, чтобы он его увидел (кэш ответа сбрасывается)
  pkill -f "node server.mjs" >/dev/null 2>&1
  sleep 1
  nohup node server.mjs >>"$BRIDGE_LOG" 2>&1 &
  echo "codex установлен, мост перезапущен" >>"$LOG"
}

# в фоне: старт приложения не ждёт
( install_codex ) >>"$LOG" 2>&1 &

# ── 5. agy: полностью необязателен ────────────────────────
if ! command -v agy >/dev/null 2>&1; then
  (
    if curl -fsSL --connect-timeout 8 --max-time 90 https://antigravity.google/cli/install.sh -o /tmp/agy.sh; then
      bash /tmp/agy.sh >>"$LOG" 2>&1 && echo "agy установлен" >>"$LOG"
    else
      echo "agy не скачался — не критично" >>"$LOG"
    fi
  ) >>"$LOG" 2>&1 &
fi

mkdir -p "$HOME/.gemini/antigravity-cli"
[ -f "$HOME/.gemini/antigravity-cli/settings.json" ] || \
  printf '{\n  "modelProvider": "gemini"\n}\n' > "$HOME/.gemini/antigravity-cli/settings.json"

say "Готово. В приложении: «Проверить подключение» или «Диагностика моста»."
