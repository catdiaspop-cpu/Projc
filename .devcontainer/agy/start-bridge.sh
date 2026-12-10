#!/usr/bin/env bash
# Автозапуск при старте Codespace: если ключ уже сохранён, поднимаем мост
# и туннель сами, без ручных шагов.
set -uo pipefail

cd "$(dirname "$0")/../../server" 2>/dev/null || exit 0

# без ключа ничего не делаем — пользователь ещё не настроил
[ -f .env ] || exit 0
grep -q '^GEMINI_API_KEY=.\+' .env 2>/dev/null || exit 0

# уже запущено? не дублируем
if pgrep -f "node server.mjs" >/dev/null 2>&1; then
  exit 0
fi

nohup bash start.sh --background > autostart.log 2>&1 &
echo "мост запускается в фоне, лог: server/autostart.log"
