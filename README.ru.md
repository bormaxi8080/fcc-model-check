# fcc-model-check

[![Buy Me a Coffee](docs/assets/brand/buy-me-a-coffee.svg)](https://buymeacoffee.com/osintech)

[English](README.md) · [Сайт](https://bormaxi8080.github.io/fcc-model-check/) · [История изменений](CHANGELOG.md)

Скрипт проверяет модели NVIDIA NIM напрямую и через псевдонимы Free Claude Code. Он сверяет маршрут по событию `request.completed` с тем же идентификатором запроса в журнале FCC. Конфигурация остаётся без изменений.

Для мониторинга смотрите `attempts`, `total_ms`, `duration_ms` и `ttft_ms` для потока. Последнее поле измеряет время до первого текстового фрагмента. `route_reason` уточняет, почему маршрут не подтверждён.

`--tier opus,sonnet` задаёт список уровней. `--all-probes` проверяет все три режима. `--list-models` запрашивает каталог с ключом NVIDIA. Отсутствие модели в списке требует проверки, но само по себе не доказывает её отключение.

Сохраните вывод `--json` в report.json и откройте его в [просмотрщике](https://bormaxi8080.github.io/fcc-model-check/?lang=ru#viewer). Файл обрабатывается локально. HTML-копия содержит названия моделей.

Для сравнения моделей откройте историю JSONL (до 10 МиБ и 10 000 запусков). Можно выбрать период, модель и маршрут. Доля успешных проверок отражает только собранные измерения.

## Мониторинг

```bash
./fcc-model-check.sh --watch 300 --strict --history "$HOME/.fcc/checks.jsonl"
./fcc-model-check.sh --stats 24h
./fcc-model-check.sh --compare
./fcc-model-check.sh --stats 7d --export csv > week.csv
./fcc-model-check.sh --export html > latest.html
./fcc-model-check.sh --export prometheus > fcc.prom
```

Первая команда повторяет проверки через 300 секунд после завершения предыдущей серии до Ctrl+C. Остальные команды работают без сети и ключей. Укажите другой файл через `--history`. Сравниваются два последних подходящих запуска. Экспорт без периода берёт последний запуск. Храните историю и выгрузки в закрытой папке.

## Быстрый старт

После установки используйте `--check-config` для проверки настроек и `--dry-run` для расчёта числа запросов без сети. `--doctor` дополнительно проверит TCP-соединение с FCC без обращения к моделям.

Нужны Bash 3.2+, curl 7.55+, jq и Python 3 с python-dotenv. Запустите FCC, укажите модели MODEL_FABLE, MODEL_OPUS, MODEL_SONNET, MODEL_HAIKU и ключ NVIDIA_NIM_API_KEY в ~/.fcc/.env. Прямые запросы расходуют квоту провайдера.

```bash
git clone https://github.com/bormaxi8080/fcc-model-check.git
cd fcc-model-check
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install python-dotenv
./fcc-model-check.sh --tier opus --strict --require-route
```

`--fcc-only` отключает прямую проверку, `--direct-only` исключает FCC. Выберите `--stream` для потока SSE или `--tools` для имитации вызова инструмента. Скрипт не выполняет предложенные моделью действия. Для автоматизации используйте `--json`, `--parallel` и `--history "$HOME/.fcc/checks.jsonl"`.

Код 1 означает ошибку настройки, отказ доступа, неверный маршрут или другую постоянную проблему. В строгом режиме код 2 означает временный сбой, лимит запросов или неубедительный ответ. В обычном режиме эти случаи допускают код 0. При отсутствии доказательств маршрута статус UNVERIFIED становится ошибкой только с `--require-route`.

Не публикуйте ключи и журналы. Подробности в [справочнике](README.md) и [правилах безопасности](SECURITY.md).

## 1.11.2 · CI проверяет статистику CLI и сайта, форматирование, ссылки, шапку сайта, производительность и файлы релиза.

## 1.12.0 · Пояснения к результатам на двух языках и формат 1.0 с поддержкой старых отчётов.
- `--explain` — Объяснить результаты проверки
- `--lang` — Язык сводки en или ru
- `--troubleshoot` — Проверить настройки и соединение перед запросами
