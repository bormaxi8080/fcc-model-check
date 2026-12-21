# FCC Model Check · integrations / интеграции

## Install / Установка

The standalone script needs Bash, jq, curl and Python 3.9+ with python-dotenv.
Run the reviewed installer from this repository with shasum available.
It checks SHA-256 using the same release and refuses to replace existing files.
For an independent check compare the digest against a trusted checkout.

Для установщика нужны Bash, shasum, jq, curl и Python 3.9+ с python-dotenv.
Установщик проверяет SHA-256 из того же релиза и останавливается, если файл уже существует.
Для независимой проверки сверьте сумму с доверенной копией исходников.

```sh
bash install.sh v1.24.0
"$HOME/.local/bin/fcc-model-check" --version
```

Homebrew uses the project itself as a tap. / Tap размещён в этом репозитории.

```sh
brew tap bormaxi8080/fcc-model-check https://github.com/bormaxi8080/fcc-model-check
brew install bormaxi8080/fcc-model-check/fcc-model-check
brew test bormaxi8080/fcc-model-check/fcc-model-check
```

## Container / Контейнер

```sh
docker run --rm --network none ghcr.io/bormaxi8080/fcc-model-check:v1.24.0 --version
docker build -t fcc-local .
docker run --rm --network none --user "$(id -u):$(id -g)" \
  -v "$HOME/.fcc:/home/fcc/.fcc:ro" fcc-local --dry-run
```

The image runs as a non-root user. A live check needs a reachable FCC_URL.
Keep secrets out of images. If GHCR requires authentication use the local build.
Контейнер запускается без root. Для реальных проверок укажите доступный FCC_URL.
Не добавляйте секреты в образ. Если GHCR требует авторизацию, используйте локальную сборку.

## GitHub Actions

Use a trusted runner with dependencies and FCC_ENV provisioned outside the checkout.
Only live mode sends model requests. Do not expose secrets to untrusted pull requests.
Используйте доверенный runner с зависимостями и FCC_ENV вне рабочей копии.
Только режим live отправляет запросы моделям. Исключите доступ недоверенных PR к секретам.

```yaml
- uses: bormaxi8080/fcc-model-check@v1.24.0
  with:
    tier: opus
    mode: dry-run
```

## Scheduling / Расписание

Choose one template under [examples](examples). Adjust the executable path, Python interpreter,
FCC environment and interval before enabling. A live run consumes quota every 15 minutes.
Set PYTHON_BIN to a virtual environment interpreter if needed. Keep archives private.
Выберите один шаблон в [examples](examples). Перед включением проверьте путь к программе,
PYTHON_BIN, настройки FCC и период. Запросы каждые 15 минут расходуют квоту. Защитите архивы.

- Linux · copy the service and timer to ~/.config/systemd/user and enable the user timer.
- macOS · replace USERNAME in the plist and install in ~/Library/LaunchAgents.
- cron · adapt the two lines in examples/crontab. The second checks rotation daily.

## Grafana

Use a node_exporter textfile directory writable by the monitoring account and readable
by the collector. Import [grafana.json](examples/grafana.json) with Prometheus as default.
Metrics include model names. Restrict access to trusted viewers.
Укажите каталог textfile для node_exporter, доступный службе мониторинга и сборщику.
Импортируйте [панель](examples/grafana.json) с Prometheus по умолчанию.
Метрики включают имена моделей. Ограничьте доступ к панели.

```sh
fcc-model-check --export prometheus > "$TEXTFILE_DIR/latest.tmp" &&
  mv "$TEXTFILE_DIR/latest.tmp" "$TEXTFILE_DIR/latest.prom"
fcc-model-check --stats 24h --export prometheus > "$TEXTFILE_DIR/day.tmp" &&
  mv "$TEXTFILE_DIR/day.tmp" "$TEXTFILE_DIR/day.prom"
```

Review support output locally before attaching it to an issue. No upload is automatic.
Проверьте вывод перед добавлением в Issue. Автоматической отправки нет.

```sh
fcc-model-check --support-bundle
fcc-model-check --check-update
```
