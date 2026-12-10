# Мост agy → веб-чат

Поднимает настоящий Antigravity CLI (`agy`) и отдаёт его как
OpenAI-совместимый `/v1/chat/completions`, чтобы наш чат с GitHub Pages
мог с ним работать.

Нужен потому, что agentrouter отвечает `401 Unauthorized` всему, что не
похоже на поддерживаемый клиент. Браузер и любой прокси проверку не проходят,
а настоящий `agy` — проходит.

## Запуск в Codespace (бесплатно, 120 core-hours/мес)

1. На github.com: **Code → Codespaces → New codespace**
2. Выбери ветку с этими файлами, тип машины — 2 ядра
3. Первый запуск сам поставит `agy` и зависимости (2–3 минуты)
4. Заполни `server/.env` (образец — `server/.env.example`):
   ```
   BRIDGE_TOKEN=длинная-случайная-строка
   GEMINI_API_KEY=sk-ключ-agentrouter
   GOOGLE_GEMINI_BASE_URL=https://agentrouter.org
   AGY_MODEL=gemini-3.8-flash
   ```
5. Запусти: `cd server && npm start`
6. В панели **Ports** найди 8080 → правый клик → **Port Visibility → Public**
7. Скопируй адрес вида `https://<codespace>-8080.app.github.dev`

## Подключение чата

В настройках чата на GitHub Pages:

| Поле | Значение |
|---|---|
| Base URL | `https://<codespace>-8080.app.github.dev/v1` |
| API-ключ | твой `BRIDGE_TOKEN` |
| Модель | значение `AGY_MODEL` |

Кнопка «Проверить OpenAI-роут» должна ответить `HTTP 200`.

## Проверка из терминала

```bash
curl -s localhost:8080/health
curl -s localhost:8080/v1/chat/completions \
  -H "Authorization: Bearer $BRIDGE_TOKEN" \
  -H "content-type: application/json" \
  -d '{"model":"gemini-3.8-flash","stream":false,
       "messages":[{"role":"user","content":"Reply with OK"}]}'
```

Если agy отвечает не так, как ожидает разборщик, посмотри сырой поток:

```bash
curl -s localhost:8080/api/raw \
  -H "Authorization: Bearer $BRIDGE_TOKEN" \
  -H "content-type: application/json" \
  -d '{"messages":[{"role":"user","content":"Reply with OK"}]}'
```

## Ограничения, о которых стоит знать

- **Память:** Codespace 2 ядра / 8 ГБ. `agy` берёт ~300 МБ, остальное свободно.
- **Сон:** без активности Codespace засыпает через ~30 минут. Это экономит квоту,
  но мост перестаёт отвечать, пока его не разбудят.
- **Квота:** 120 core-hours в месяц на бесплатном тарифе; 2-ядерная машина
  тратит 2 часа квоты за 1 час работы. Останавливай Codespace, когда не нужен.
- **Адрес:** публичный URL меняется при пересоздании Codespace. Тогда обнови
  Base URL в чате.
- **Пароль обязателен:** порт виден из интернета, `BRIDGE_TOKEN` — единственная защита.
