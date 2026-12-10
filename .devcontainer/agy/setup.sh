#!/usr/bin/env bash
# Подготовка Codespace: ставит Antigravity CLI (agy) и зависимости моста.
set -euo pipefail

echo "== 1/4: Antigravity CLI =="
if command -v agy >/dev/null 2>&1; then
  echo "agy уже установлен: $(agy --version 2>/dev/null || echo '?')"
else
  curl -fsSL https://antigravity.google/cli/install.sh | bash
  export PATH="$HOME/.local/bin:$PATH"
  echo "agy установлен: $(agy --version 2>/dev/null || echo '?')"
fi

echo "== 2/4: конфиг agy (режим API-ключа, без Google-логина) =="
mkdir -p "$HOME/.gemini/antigravity-cli"
SETTINGS="$HOME/.gemini/antigravity-cli/settings.json"
if [ -f "$SETTINGS" ]; then
  cp "$SETTINGS" "$SETTINGS.bak.$(date +%s)"
fi
cat > "$SETTINGS" <<'JSON'
{
  "modelProvider": "gemini"
}
JSON
echo "записан $SETTINGS"

echo "== 3/4: зависимости моста =="
cd "$(dirname "$0")/../../server"
npm install --omit=dev --no-audit --no-fund

echo "== 4/4: готово =="
cat <<'TXT'

Дальше:
  1. Заполни server/.env  (BRIDGE_TOKEN, GEMINI_API_KEY)
  2. Запусти мост:        cd server && npm start
  3. Нажми на порт 8080  →  открой его публичный адрес
  4. В нашем чате (GitHub Pages) вставь:
       Base URL = этот адрес + /v1
       Ключ     = BRIDGE_TOKEN
       Модель   = то, что в AGY_MODEL
  5. Первый запуск можно проверить так:  curl <адрес>/health

TXT
