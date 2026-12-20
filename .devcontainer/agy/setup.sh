#!/usr/bin/env bash
# Подготовка Codespace: ставит Antigravity CLI (agy) и зависимости моста.
set -uo pipefail   # без -e: сетевая ошибка не должна ломать setup целиком

echo "== 1/5: Antigravity CLI =="
if command -v agy >/dev/null 2>&1; then
  echo "agy уже установлен: $(agy --version 2>/dev/null || echo '?')"
else
  # agy нужен только для gemini-моделей: его отсутствие не должно ломать setup
  curl -fsSL --connect-timeout 8 --max-time 90 https://antigravity.google/cli/install.sh -o /tmp/agy.sh \
    && bash /tmp/agy.sh \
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
cd "$(dirname "$0")/../../server" || exit 1
npm install --omit=dev --no-audit --no-fund || echo "!npm install не прошёл — мост попробует сам при старте"

# сразу проверяем, что мост вообще импортируется: иначе порт будет пустым
if node --check server.mjs >/dev/null 2>&1; then
  echo "мост: синтаксис в порядке"
else
  echo "!мост: синтаксическая ошибка в server.mjs — смотри лог"
fi

echo "== 5/5: готово =="
cat <<'TXT'

Дальше:
  Мост поднимается сам при старте окружения (server/bootstrap.sh).
  1. Открой приложение → «Проверить подключение»
  2. Порт 8080 должен быть публичным: Codespaces → Ports → 8080 → Public
  3. Если мост молчит — смотри server/bridge.log внутри окружения
  4. В нашем чате (GitHub Pages) вставь:
       Base URL = этот адрес + /v1
       Ключ     = BRIDGE_TOKEN
       Модель   = то, что в AGY_MODEL
  5. Первый запуск можно проверить так:  curl <адрес>/health

TXT
