# Почему 401 и что с этим делать

## Короткий ответ

`401` у agentrouter — это не «плохой ключ». Это **отказ неподдерживаемому клиенту**.
Официально они пишут: *«401 Unauthorized обычно вызван неподдерживаемым клиентом»*,
и в белом списке есть `codex`, `claude-code`, `antigravity`, `opencode` — но **нет браузера**.

Наш чат на GitHub Pages — это браузер. Отсюда 401, сколько бы правильным ни был ключ.

Вывод: нужен **настоящий клиент из списка**. `codex` — самый простой из них,
потому что agentrouter публикует для него готовую конфигурацию.

## Как это работает

Мост запускает `codex exec --json` и переводит его поток в привычный чат.
Ключ подставляется в окружение, браузер его не видит.

```
телефон → мост (/v1/chat/completions) → codex exec → agentrouter
```

## Запуск (на любой Linux-машине: Codespace, сервер, ПК)

```bash
# 1. codex
npm install -g @openai/codex
codex --version

# 2. мост
cd server
npm install
GEMINI_API_KEY=sk-твой-ключ DRIVER=codex node server.mjs
```

Мост сам создаст `~/.codex/config.toml` с провайдером AgentRouter:

```toml
model = "gpt-6.2-astra"
model_provider = "AgentRouter"
[model_providers.AgentRouter]
name = "AgentRouter"
base_url = "https://agentrouter.org/v1"
env_key = "CODEX_GATEWAY_API_KEY"
wire_api = "responses"
```

## Проверка

```bash
curl -s localhost:8080/health
# должно быть: "driver":"codex", "codex":"есть"

curl -s localhost:8080/api/raw \
  -H "Authorization: Bearer <ключ>" \
  -H 'content-type: application/json' \
  -d '{"messages":[{"role":"user","content":"Reply with OK"}]}'
```

## Режимы драйвера

| `DRIVER` | Что делает |
|---|---|
| `codex` | всегда через codex CLI — поддерживаемый клиент |
| `agy` | через Antigravity CLI, только Gemini-модели |
| `passthrough` | напрямую в шлюз, без клиента (может дать 401) |
| `auto` (по умолчанию) | codex если установлен, иначе passthrough |

## Если codex тоже отвечает 401

Тогда причина глубже: аккаунт, права ключа или регион. Смотри
`Requests` в консоли agentrouter — если запрос доходит, дело в ответе модели,
если нет — блокируется на входе.

Проверить напрямую, без моста:

```bash
CODEX_GATEWAY_API_KEY=sk-твой-ключ codex exec --json \
  --skip-git-repo-check "Reply with OK"
```
