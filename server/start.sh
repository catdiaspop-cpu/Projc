#!/usr/bin/env bash
# Одна команда: ставит agy, поднимает мост, открывает публичный туннель
# и печатает ссылку, по которой наш чат настроится сам.
set -uo pipefail

cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
PAGE="https://catdiaspop-cpu.github.io/Projc/"

say()  { printf '\n\033[1;36m%s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

# ── 0. настройки ────────────────────────────────────────────
if [ -f .env ]; then
  # shellcheck disable=SC1091
  set -a; . ./.env; set +a
fi

if [ -z "${GEMINI_API_KEY:-}" ]; then
  say "Нужен ключ agentrouter (console → API Token)."
  printf 'Вставь ключ и нажми Enter (на экране не отображается): '
  read -rs GEMINI_API_KEY
  echo
  [ -n "$GEMINI_API_KEY" ] || die "Без ключа не заработает."
fi

[ -n "${BRIDGE_TOKEN:-}" ] || BRIDGE_TOKEN="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
[ -n "${GOOGLE_GEMINI_BASE_URL:-}" ] || GOOGLE_GEMINI_BASE_URL="https://agentrouter.org"
[ -n "${AGY_MODEL:-}" ] || AGY_MODEL="gemini-3.8-flash"
[ -n "${AGY_CWD:-}" ] || AGY_CWD="$ROOT"

export GEMINI_API_KEY BRIDGE_TOKEN GOOGLE_GEMINI_BASE_URL AGY_MODEL AGY_CWD
export PORT="${PORT:-8080}"

cat > .env <<ENVFILE
# создано автоматически $(date -Iseconds)
BRIDGE_TOKEN=$BRIDGE_TOKEN
GEMINI_API_KEY=$GEMINI_API_KEY
GOOGLE_GEMINI_BASE_URL=$GOOGLE_GEMINI_BASE_URL
AGY_MODEL=$AGY_MODEL
AGY_CWD=$AGY_CWD
AGY_MODE=${AGY_MODE:-accept-edits}
PORT=$PORT
ENVFILE
chmod 600 .env
ok "настройки сохранены в server/.env"

# ── 1. agy ──────────────────────────────────────────────────
if command -v agy >/dev/null 2>&1; then
  ok "agy уже стоит: $(agy --version 2>/dev/null | head -1)"
else
  say "Ставлю Antigravity CLI (~100 МБ, минута)…"
  curl -fsSL https://antigravity.google/cli/install.sh | bash || die "не удалось поставить agy"
  export PATH="$HOME/.local/bin:$PATH"
  ok "agy установлен"
fi

# конфиг: режим API-ключа, без Google-логина
mkdir -p "$HOME/.gemini/antigravity-cli"
printf '{\n  "modelProvider": "gemini"\n}\n' > "$HOME/.gemini/antigravity-cli/settings.json"
ok "конфиг agy: modelProvider=gemini"

# ── 2. зависимости моста ────────────────────────────────────
if [ ! -d node_modules ] || [ package.json -nt node_modules ]; then
  npm install --omit=dev --no-audit --no-fund >/dev/null 2>&1 && ok "зависимости моста готовы"
fi

# ── 3. мост ─────────────────────────────────────────────────
say "Запускаю мост на порту $PORT…"
node server.mjs > bridge.log 2>&1 &
BRIDGE_PID=$!

cleanup() {
  echo
  say "Останавливаю…"
  [ -n "${TUNNEL_PID:-}" ] && kill "$TUNNEL_PID" 2>/dev/null
  kill "$BRIDGE_PID" 2>/dev/null
  wait 2>/dev/null
  exit 0
}
trap cleanup INT TERM

for i in $(seq 1 40); do
  if curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then break; fi
  sleep 0.5
done
if ! curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
  warn "мост не поднялся, вот лог:"
  tail -20 bridge.log
  die "смотри ошибку выше"
fi
ok "мост работает"

# ── 4. публичный туннель ────────────────────────────────────
#
# Важно: Cloudflare стоит ТОЛЬКО между телефоном и мостом.
# Запросы к agentrouter делает сам agy напрямую, поэтому его
# заголовки и IP Cloudflare не видит — проверку клиента это не ломает.
CF_BIN=".bin/cloudflared"
if [ ! -x "$CF_BIN" ]; then
  say "Скачиваю cloudflared (~35 МБ)…"
  mkdir -p .bin
  case "$(uname -m)" in
    aarch64|arm64) CF_ARCH=arm64 ;;
    *)             CF_ARCH=amd64 ;;
  esac
  curl -fsSL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$CF_ARCH" -o "$CF_BIN" \
    || die "не удалось скачать cloudflared"
  chmod +x "$CF_BIN"
  ok "cloudflared готов"
fi

say "Открываю публичный адрес…"
"$CF_BIN" tunnel --no-autoupdate --url "http://127.0.0.1:$PORT" > tunnel.log 2>&1 &
TUNNEL_PID=$!

PUBLIC_URL=""
for i in $(seq 1 60); do
  PUBLIC_URL="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' tunnel.log 2>/dev/null | head -1)"
  [ -n "$PUBLIC_URL" ] && break
  sleep 1
done
[ -n "$PUBLIC_URL" ] || { tail -20 tunnel.log; die "туннель не поднялся"; }
ok "адрес: $PUBLIC_URL"

# ── 5. ссылка для чата ──────────────────────────────────────
LINK="$(node -e '
  const cfg = {
    base: process.argv[1] + "/v1",
    key: process.argv[2],
    model: process.argv[3],
  };
  const b64 = Buffer.from(JSON.stringify(cfg), "utf8").toString("base64")
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  process.stdout.write(process.argv[4] + "#s=" + b64);
' "$PUBLIC_URL" "$BRIDGE_TOKEN" "$AGY_MODEL" "$PAGE")"

cat <<TXT

════════════════════════════════════════════════════════════
  ГОТОВО. Осталось одно действие.

  Открой на телефоне эту ссылку — чат настроится сам:

TXT
printf '  \033[4;36m%s\033[0m\n' "$LINK"
cat <<TXT

  (ссылку можно скопировать: она сохранена в server/link.txt)

  Модель: $AGY_MODEL
  Мост:   $PUBLIC_URL
  Лог:    server/bridge.log

  Это окно должно оставаться открытым. Ctrl+C — остановить.
════════════════════════════════════════════════════════════

TXT

printf '%s\n' "$LINK" > link.txt

if [ "${1:-}" = "--background" ]; then
  say "Мост и туннель работают в фоне. Ссылка сохранена в server/link.txt"
  # держим процесс живым, но без спама в консоль
  wait
else
  say "Живой лог:"
  tail -f bridge.log
fi
