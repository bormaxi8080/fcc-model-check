# fcc-model-check

[![Buy Me a Coffee](docs/assets/brand/buy-me-a-coffee.svg)](https://buymeacoffee.com/osintech)

[Русский](README.ru.md) · [Releases](https://github.com/bormaxi8080/fcc-model-check/releases/latest) · [Interactive demo and reference](https://bormaxi8080.github.io/fcc-model-check/) · [Changelog](CHANGELOG.md)

[Latency study and data](reports/2026-12-21/README.md) · [Research plan](ROADMAP.md) · [TODO](TODO.md)

A read-only Bash health check for **Free Claude Code (FCC)** and **NVIDIA NIM**.
For each configured tier, it tests both the upstream NVIDIA model and the
Claude-compatible alias through FCC. It never changes the FCC configuration.

| Tier | FCC alias | Configuration |
|---|---|---|
| FABLE | `claude-fable-5` | `MODEL_FABLE` |
| OPUS | `claude-opus-5` | `MODEL_OPUS` |
| SONNET | `claude-sonnet-4-20250514` | `MODEL_SONNET` |
| HAIKU | `claude-haiku-4-20250514` | `MODEL_HAIKU` |

## Requirements and usage

- Bash (including macOS Bash 3.2), `curl` 7.55+ (header input from stdin), and `jq`
- Python 3.9+ with `python-dotenv` available to that interpreter
- A running FCC server and an NVIDIA NIM key
- FCC model mappings in `~/.fcc/.env`

If needed, install the Python dependency in your chosen Python environment:

```bash
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install python-dotenv
```

Clone the repository:

```bash
git clone https://github.com/bormaxi8080/fcc-model-check.git
cd fcc-model-check
```

Run from the repository, or copy the standalone script to a directory on `PATH`:

```bash
bash ./fcc-model-check.sh
bash ./fcc-model-check.sh --strict
```

`PYTHON_BIN` can point to a Python interpreter that already has `python-dotenv`,
including the Python environment used by FCC.

## Configuration and credentials

Example model configuration (model availability is controlled by NVIDIA):

```dotenv
MODEL_FABLE=nvidia_nim/nvidia/nemotron-3-ultra-550b-a55b
MODEL_OPUS=nvidia_nim/nvidia/nemotron-3-ultra-550b-a55b
MODEL_SONNET=nvidia_nim/nvidia/nemotron-3-ultra-550b-a55b
MODEL_HAIKU=nvidia_nim/nvidia/nemotron-3.5-lightning-30b-a3b
```

The file is parsed with `python-dotenv`, never executed as shell code. Quoting,
spaces, comments, `export`, and escaped values follow dotenv rules. Model
mappings are read from this file. An exported `NVIDIA_NIM_API_KEY` takes
precedence over its file value.

Both plain keys and FCC's JSON arrays of numbered keys are supported:

```dotenv
NVIDIA_NIM_API_KEY=nvapi-placeholder
```

or:

```dotenv
NVIDIA_NIM_API_KEY="[\"nvapi-placeholder-1\",\"nvapi-placeholder-2\"]"
```

By default the direct probe selects **key 1**, matching FCC's default selection. It does
not rotate credentials or send the entire JSON array as a bearer token. Invalid
or empty key arrays fail before any API requests. Keys are not printed.

| Variable | Default | Purpose |
|---|---|---|
| `FCC_ENV` | `$HOME/.fcc/.env` | dotenv file with models and credentials |
| `FCC_URL` | `http://127.0.0.1:8082` | FCC base URL |
| `FCC_TOKEN` | `freecc` | FCC proxy bearer token |
| `FCC_LOG` | `$HOME/.fcc/logs/server.log` | Local FCC JSON log for route verification |
| `PYTHON_BIN` | `python3` | Interpreter with `python-dotenv` |
| `NVIDIA_URL` | `https://integrate.api.nvidia.com/v1/chat/completions` | Direct endpoint |
| `NVIDIA_NIM_API_KEY` | From `FCC_ENV` | Process-level credential override, plain key or JSON array |
| `STRICT` | `0` | Set to `1` for strict status reporting; equivalent to `--strict` |
| `RETRY_ATTEMPTS` | `3` | Maximum attempts per HTTP probe |
| `RETRY_DELAY` | `2` | Delay between transient retries, in seconds |
| `DIRECT_MAX_TOKENS` | `64` | Direct probe token budget |
| `FCC_MAX_TOKENS` | `256` | Initial FCC token budget |
| `FCC_RETRY_MAX_TOKENS` | `1024` | Budget for one empty/truncated-answer retry |
| `DIRECT_CONNECT_TIMEOUT` | `15` | Direct connect timeout, seconds |
| `DIRECT_MAX_TIME` | `180` | Direct request timeout, seconds |
| `FCC_CONNECT_TIMEOUT` | `5` | FCC connect timeout, seconds |
| `FCC_MAX_TIME` | `180` | FCC request timeout, seconds |

Retry counts and token budgets must be positive integers. Timeouts and delay
accept non-negative numbers in seconds (curl's zero timeout disables that limit).

## Preflight

Use `--check-config` to validate selected model mappings and identify shared models. Use `--dry-run` to preview paths and initial request count. Both are offline. `--doctor` also tests TCP reachability of FCC with a three-second connection timeout unless using `--direct-only`. No inspection calls a model or authenticates a key. An unreadable log is a warning unless route proof is required. Use `--json` for the separate inspection object. History is reserved for probe runs.

## What is verified

The direct probe strips the `nvidia_nim/` prefix and sends an OpenAI-compatible
request to NVIDIA. It uses `temperature: 0`, `stream: false`, and
`chat_template_kwargs.enable_thinking: false` where supported.

The FCC probe sends `POST /v1/messages` using a Claude alias. Each probe requests
an exact marker, for example `HAIKU_ALIAS_OK`. Thinking blocks are not included
in the final-text comparison. Both paths print the stop/finish reason and token
usage; the FCC path also prints content block types.

A valid HTTP 200 with a different or empty final answer is **INCONCLUSIVE**.
Malformed JSON or an error envelope returned with HTTP 200 is an **ERROR**.

An empty/whitespace-only or token-truncated FCC response gets one additional
probe with `FCC_RETRY_MAX_TOKENS`, provided it exceeds `FCC_MAX_TOKENS`. This
semantic retry is separate from `RETRY_ATTEMPTS`, so it also works when the HTTP
retry count is 1. The retry has its own bounded HTTP retry budget. Only the final
probe result is counted. Set both token budgets equal to disable the extra probe.

### Actual upstream route

FCC may return the requested alias in `.model`; that field does not prove which
upstream model handled the request. The script captures the `request-id` (or
`x-request-id`) response header and looks for the corresponding
`request.completed` event in the FCC JSON log. It prints the event's
`provider_id/model` as the **actual route** and compares it to `MODEL_*`.

- **VERIFIED**: the correlated log event matches the configured model.
- **MISMATCH**: the observed route differs; this is a hard failure, including when
  a fallback successfully answered through a different model.
- **UNVERIFIED**: the log is missing/unreadable, the header is absent, or a matching
  event is unavailable. HTTP and semantic checks still run. This condition alone
  does not fail strict mode; it is not proof of the upstream mapping.

The lookup reads at most the last 1 MiB and briefly waits for log writes. For a
remote FCC server, supply its accessible JSON log with `FCC_LOG`, or expect
UNVERIFIED route status. Do not use an unrelated local server's log as evidence.

## Failure categories and retries

| Result | Meaning | HTTP retry |
|---|---|---|
| PASS | HTTP 200 and exact final-text marker | No |
| INCONCLUSIVE | Valid response, final text does not match | One larger-budget FCC retry for empty/truncated answers |
| AUTH | HTTP 401 or 403 | No |
| EOL | HTTP 410; model retired on the endpoint | No |
| 404 | Model, alias, or endpoint unavailable | No |
| RATE-LIMIT | HTTP 429 | No |
| TEMPORARY | HTTP 500/502/503/504, FCC 529 or a direct NVIDIA 400 explicitly reporting a degraded function | Yes, except HTTP 400 |
| ERROR | Other errors, invalid response, or route mismatch | No |

AUTH failures have a separate summary column. Check the selected NVIDIA key or
FCC proxy token before drawing conclusions about model availability. A 410
requires replacing the affected model; updating FCC alone cannot restore it.

FCC error bodies describing overload or upstream 503 may be classified as
TEMPORARY even with a non-standard HTTP status. Explicit 401/403/404/410 statuses
retain their dedicated categories.

curl errors 6, 7, 18, 28, 35, 52, 55, and 56 are retried as temporary transport
failures. These include DNS resolution, connection, timeout, TLS handshake, and
interrupted transfers. After retries, they remain TEMPORARY.

## Exit codes

| Exit | Default mode | Strict mode (`--strict` or `STRICT=1`) |
|---|---|---|
| `0` | No hard failures; temporary/rate-limit/inconclusive results may remain | All HTTP and semantic probes pass |
| `1` | Hard failure or invalid configuration/prerequisite | Same; takes precedence over exit 2 |
| `2` | Not used | Temporary failures, rate limits, or inconclusive semantics remain |

Hard failures include AUTH, EOL, 404, invalid HTTP 200 bodies, route mismatches,
missing model settings, and unexpected errors. Strict mode is suitable for
monitoring or CI that must not report success during provider outages. Route
verification remains a separately reported observation, as described above.

Example interpretation:

- Direct PASS + FCC failure: investigate FCC configuration, translation, proxy
  authentication, and provider conditions during the FCC request.
- Direct AUTH + FCC PASS: investigate how the direct probe selected/read its key.
- Direct/FCC 410: replace the retired upstream model.
- HTTP 200 + empty text: inspect stop reason and usage; a reasoning model may
  exhaust its budget before producing final text.

By default the probes check short text generation. Use one optional mode at
a time on either path.

- `--stream` checks the assembled SSE text and a final [DONE] or message_stop
  event. It measures elapsed time to the first nonempty text delta (TTFT).
- `--tools` requests one synthetic echo_marker call and validates its name and
  argument without executing it. Unsupported tool choices may return HTTP errors.
- Reports identify the probe as text, stream or tools. Use the separate long-context capability for longer input.

## Regression tests

```bash
python3 -m pip install jsonschema
python3 -B -m unittest discover -s tests -v
```

The tests use a temporary local HTTP server and dummy credentials. They exercise
the actual Bash/curl path, dotenv and key-array handling, response classification,
retry budgets, strict exit codes, and request-correlated route verification.
They do not call external providers or edit the real FCC configuration.

## Security

Never commit `~/.fcc/.env` or real API keys. Raw error bodies and answer text are suppressed. Model names, paths and request identifiers may still be sensitive. Use only synthetic checks.

## License

This project is distributed under the [MIT License](LICENSE).

## CLI filters and automation

```bash
./fcc-model-check.sh --version
./fcc-model-check.sh --tier opus --fcc-only
./fcc-model-check.sh --direct-only --strict --json
```

Supply a comma-separated selection such as `--tier opus,sonnet`. `--all-probes` runs text, stream and tools in order (up to 24 initial requests across all tiers). The [report schema](docs/data/report.schema.json) describes probe results. Use `--list-models` to GET the NVIDIA catalog at `/v1/models` or a trusted `NVIDIA_MODELS_URL` with the direct key. Exit 1 if any selected mapping is absent. Absence is not proof of retirement. Shared mappings are flagged by `--check-config`.

Choose from FABLE, OPUS, SONNET or HAIKU (case insensitive). By default all
tiers and both paths run. FCC-only mode requires model mappings but no NVIDIA
key. A completed `--json` run writes one object with `version`, `exit_code`
and ordered `results`. Each item identifies the tier, model, path, status,
route verdict and actual route when available. Setup errors go to stderr
and exit 1 without a report. See the [changelog](CHANGELOG.md).

Use `--parallel` to check up to four tiers concurrently. The direct and FCC
checks inside each tier remain sequential. Output stays in tier order.
Each HTTP attempt prints curl's transfer time. JSON `latency_ms` describes
the last attempt, excluding earlier retries, pauses and log lookup.
`--require-route` turns missing route evidence on a successful FCC response
into exit 1 and is incompatible with `--direct-only`.

Each JSON result includes HTTP status, attempt count (including semantic retries), total wall time in milliseconds, optional streaming TTFT and a route reason when evidence is unavailable. The report includes duration_ms. Retryable HTTP responses respect Retry-After (seconds or HTTP date, capped at 60 seconds) with RETRY_DELAY as the minimum. Rate limits still end the check without retries. Missing log, unreadable log, missing request ID and missing completion event are separate diagnoses.

### Monitoring

Schedule this command with your existing scheduler using absolute paths.
Keep history outside the repository and rotate it periodically.

```bash
./fcc-model-check.sh --strict --history "$HOME/.fcc/checks.jsonl"
jq -s 'group_by(.exit_code) | map({exit_code: .[0].exit_code, runs: length})' "$HOME/.fcc/checks.jsonl"
```

Each completed run appends a single UTC timestamped JSON report, including
failed checks. New files are private (0600). Reports contain model identifiers,
not prompts or raw response bodies. A history write error exits 1 even if
the probe report itself indicates success.

### Offline statistics and integrations

Use `--watch 300` to repeat probes five minutes after each run until Ctrl+C. Each run consumes quota. Save history explicitly with `--history`. With `--json` the watcher prints a separate JSON object for each completed run. Use a scheduler instead when you need each exit status.

```bash
./fcc-model-check.sh --watch 300 --strict --history "$HOME/.fcc/checks.jsonl"
# Run the following separately, without keys or an FCC connection.
./fcc-model-check.sh --stats 24h
./fcc-model-check.sh --stats 7d --tier opus,sonnet --json
./fcc-model-check.sh --compare --fcc-only
./fcc-model-check.sh --stats 30d --export csv > month.csv
./fcc-model-check.sh --export html > latest.html
./fcc-model-check.sh --export prometheus > fcc.prom.tmp && mv fcc.prom.tmp fcc.prom
```

The offline modes read `~/.fcc/checks.jsonl` or the path passed to `--history`. Select a positive number of hours or days. Counts and pass percentages describe sampled probes grouped by tier, path, probe and model. Mean, median and nearest-rank P95 use available final-attempt timings. Compare uses the last two matching records in append order. A positive delta means a slower result. Export alone reads the latest matching record. Place the Prometheus file in your node_exporter textfile collector directory. Rotate histories and keep report permissions private. Never redirect output back into the input history.

Offline commands return 1 for missing, invalid or insufficient history and 0 after a successful analysis regardless of historical failures. Their JSON is an analysis result, separate from the probe schema.

## Reading a report

Save a completed run with `./fcc-model-check.sh --json > report.json`. Open it in the [local report viewer](https://bormaxi8080.github.io/fcc-model-check/#viewer). The viewer checks the input, renders fields as text and makes an offline HTML copy. No report is uploaded. Keep exported model names private. Use Clear to remove the rendered results.

The same viewer accepts JSONL history (up to 10 MiB and 10,000 runs). Filter the last 24 hours, 7 days or 30 days relative to your clock. The dashboard compares probe pass rates, latency, errors and FCC routing. By default each chart bar is an average of final attempts in a time interval. Missing observations do not count as failures.

## Website tools

[Choose tiers and build commands](https://bormaxi8080.github.io/fcc-model-check/#builder) or open the [Russian interface](https://bormaxi8080.github.io/fcc-model-check/?lang=ru). Share a demo via its link or link directly to a reference entry. Run browser tests with Playwright and axe-core 4.10.3 installed (set AXE_PATH to the local axe.min.js file if needed).

See [CONTRIBUTING.md](CONTRIBUTING.md) for local brand verification and the release procedure.

## Website maintenance

The static site uses OSINTech 1.17.0 styles and approved brand assets. After
updating the CLI version, CHANGELOG or README tables, run `python3 tools/site.py`
and commit the generated data, precache list and Homebrew formula. Preview with `python3 -m http.server 8000 --bind 127.0.0.1 --directory docs`.
GitHub Actions checks the generated data and exercises the site at three
viewport widths before deploying only `docs/` from main to GitHub Pages.

[Installation, container, Homebrew, GitHub Action and monitoring examples](INTEGRATIONS.md)

## Advanced usage

Check CLI and browser statistics, formatting, internal links, header rendering, Lighthouse and release downloads in CI.

### Diagnostics

Explain probe outcomes in English or Russian and identify schema 1.0 while accepting legacy reports.
- `--explain` — Explain a live run
- `--lang` — Select en or ru for probe summaries
- `--troubleshoot` — Check config and connectivity before live probes

### Direct keys

Check configured direct keys sequentially on one tier. Stop on rate limiting and never print credentials.
- `--check-keys` — Check up to 16 keys on Haiku or one chosen tier
- `--key-index` — Select a direct key starting at 1

### Benchmarks

Benchmark repeated probes with P95, median TTFT, wall time, paired FCC delta and reported output tokens per transfer second. Stop on AUTH or 429.
- `--benchmark` — Repeat probes. Preview initial requests with --dry-run
- `--runs` — Run 1–50 times, default 3
- `--baseline` — Compare P95 to saved benchmark JSON

### Monitoring thresholds

Monitor strict runs with thresholds. Set FCC_WEBHOOK_URL for HTTPS or FCC_TELEGRAM_TOKEN and FCC_TELEGRAM_CHAT. Send only incident and recovery text when explicitly enabled. History retains original probes.
- `--max-latency` — Last attempt limit in ms
- `--max-ttft` — First text limit in ms for streaming
- `--alert-after` — Consecutive failures before notification with --watch
- `--notify` — desktop, webhook, discord or telegram

### Capabilities

Select one extra probe per run. Long context sends 8192 filler words and can consume substantial quota. No tool is executed.
- `--capability` — structured, system, conversation, unicode, parallel-tools or long-context

### Profiles

Use --profile NAME first to select ~/.fcc/profiles/NAME/{.env,server.log,checks.jsonl}. Ignore the ambient NVIDIA key. Endpoint and FCC_TOKEN still come from the process.
- `--profile` — Choose a local file profile as the first option

### History maintenance

Manage JSONL history offline. Preview with --dry-run. Changes save a private full backup beside the original. Schedule --rotate-mib periodically.
- `--history-info` — Count runs and bytes
- `--history-rotate` — Archive all runs
- `--history-prune` — Retain recent entries, e.g. 90d
- `--rotate-mib` — Rotate at a specified size

### Terminal menu

Choose a tier, probe or history export in a terminal. Confirm live requests after preview. Exports require a new file.
- `--interactive` — Open the terminal menu

### Dashboard

Explore [Dashboard](https://bormaxi8080.github.io/fcc-model-check/?view=dashboard) with UTC dates, probe filters, paths, retry counts, hourly errors and selectable percentile, pass rate and TTFT charts.

### Report comparison

Compare two complete local reports and inspect observed FCC routes. Record three Lighthouse runs and check their median.

### Setup and troubleshooting

Build benchmark and monitoring commands, select OS setup steps and use shared diagnostic advice for reports and symptoms.

### Offline mode and export

Use system theme, offline public assets, file drops, full screen, SVG and PNG charts, print to PDF, section search and permanent release links.

### Distribution

Distribute a checksummed installer, tap formula, container, composite action and scheduler and Grafana examples.
- `--check-update` — Query the latest GitHub release
- `--support-bundle` — Preview a 30-day aggregate summary before sharing

Examples. Live benchmarks consume quota. The dry run only prints a request estimate.

```bash
./fcc-model-check.sh --interactive --lang en
./fcc-model-check.sh --benchmark --tier opus --runs 3 --dry-run
./fcc-model-check.sh --benchmark --tier opus --runs 3 --json > baseline.json
./fcc-model-check.sh --benchmark --tier opus --runs 3 --baseline baseline.json
./fcc-model-check.sh --history-prune 90d --dry-run
```
