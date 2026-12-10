#!/usr/bin/env bash
# Подготовка Codespace: ставит Antigravity CLI (agy) и зависимости моста.
set -euo pipefail

echo "== 1/5: Antigravity CLI =="
if command -v agy >/dev/null 2>&1; then
  echo "agy уже установлен: $(agy --version 2>/dev/null || echo '?')"
else
  # agy нужен только для gemini-моделей: его отсутствие не должно ломать setup
  curl -fsSL https://antigravity.google/cli/install.sh | bash \
    || echo "!agy не установился — не критично, работаем через codex"
  export PATH="$HOME/.local/bin:$PATH"
  echo "agy: $(agy --version 2>/dev/null || echo 'нет')"
fi

echo "== 2/5: codex (поддерживаемый клиент agentrouter) =="
# Без codex мост уходит в passthrough, и шлюз отвечает 401.
if command -v codex >/dev/null 2>&1; then
  echo "codex уже установлен: $(codex --version 2>/dev/null || echo '?')"
elif command -v npm >/dev/null 2>&1; then
  npm install -g @openai/codex >/dev/null 2>&1 \
    && echo "codex установлен: $(codex --version 2>/dev/null || echo '?')" \
    || echo "!npm не смог поставить codex — мост пойдёт в passthrough"
else
  echo "!нет npm: codex не установлен"
fi

echo "== 3/5: конфиг agy (режим API-ключа, без Google-логина) =="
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

echo "== 4/5: зависимости моста =="
cd "$(dirname "$0")/../../server"
npm install --omit=dev --no-audit --no-fund

echo "== 5/5: готово =="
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
