# FCC latency study · 2026-12-21

For consecutive HAIKU requests, reducing the provider window from five seconds to two
cut median completion time from **4.78 s to 1.99 s** in a small follow-up.
The original limit delayed admission even when NVIDIA had already finished the
previous response. Keep production settings unchanged until quota and sustained
load have been checked. See the [plan](../../ROADMAP.md) and [tasks](../../TODO.md).

## Выводы

При лимите один запрос за пять секунд FCC задерживал отправку следующего
запроса даже после завершения предыдущего. Для повторных запросов HAIKU
медиана ожидания допуска сократилась с 2,38 с до 43 мс при окне в две секунды.
Время до получения полного ответа сократилось на 58,4%. Измерения относятся
к короткому ответу одной модели. Новый интервал проверяли только на временных
экземплярах. До внедрения нужно подтвердить квоту и устойчивость под нагрузкой.

Отключение reasoning ускоряло прямые запросы, но при частых обращениях выигрыш
скрывала очередь. Были и задержки за пределами FCC. В самом долгом запросе
через FCC из 45,84 с на обмен с NVIDIA ушло 45,82 с.

## Method

Two isolated FCC 6.19.65 instances used the same NVIDIA NIM model
`nvidia/nemotron-3.5-super-vl-120b-a12b` and HAIKU alias. Both limited admission
to one start per five seconds and one active operation. F used the client policy
and inherited tier preference. The test client supplied no reasoning preference.
E set the tier to off. No production server or configuration was changed.

The prompt asked for the single word BLUE at temperature 0 with a 256-token
ceiling. Direct probes replayed the upstream JSON captured from F, with the
changes listed below. B matched the body captured from E. Ten blocks per
scenario each contained three consecutive requests. Scenario order varied.
The direct client and FCC used separate connection pools. A temporary timing
harness measured the provider admission call, outbound HTTP and response stream.
The installed fcc-model-check 1.24.2 independently verified both HAIKU routes
with strict streaming probes. The harness metrics are not CLI output.

## Main results

All times below are milliseconds. TTFT measures time to the first visible text.
P95 uses nearest rank. Each row contains 30 completed responses.

| ID | Path and change from F's upstream body | Median | TTFT | P95 |
|---|---|---:|---:|---:|
| A | Direct, chat_template_kwargs.enable_thinking=false | 644 | 553 | 2,277 |
| B | Direct, reasoning_effort=none | 577 | 529 | 886 |
| C | Direct, unchanged streaming body | 1,877 | 1,854 | 6,839 |
| D | Direct, stream=false, omit stream_options | 2,100 | — | 5,096 |
| E | FCC, reasoning off | 4,653 | 4,600 | 5,428 |
| F | FCC, inherited reasoning | 4,367 | 4,364 | 16,766 |

All 180 retained responses matched the marker. Direct C returned HTTP 502 once
and B returned HTTP 503 once. Both were retried. The failed attempts are absent
from the CSV and the latency percentiles. One F result includes an internal retry.
These are completion timings, not an estimate of first-attempt availability.

## Where time went

| Scenario | First in block | Next two | Queue on next two | Next two with 2 s window | Queue with 2 s window |
|---|---:|---:|---:|---:|---:|
| E | 949 | 4,887 | 4,134 | 1,872 | 1,267 |
| F | 2,964 | 4,777 | 2,376 | 1,987 | 43 |

The two-second control held concurrency and admission count at one. It used
four blocks per scenario, so the last two columns each cover eight requests
versus twenty at baseline. These runs occurred later. Provider load varied.
The queue measurements support testing the shorter window. The exact percentage
gain may change with workload.

- For single-attempt E and F requests the median residual after subtracting
  queue and upstream time per request was 9 and 10 ms respectively. First-text
  relay took 4 and 1 ms. Independent medians do not add up to a median total.
- In three simultaneous F pairs the second admitted request waited 4,994–5,000 ms.
  Raising concurrency alone would leave the one-start-per-window limit in place.
- The slowest F response took 45.84 s, including 45.82 s upstream. Direct A also
  reached 43.93 s. Queue tuning cannot remove such upstream delays.
- Three short/long pairs with 4,096 additional repeated words gave inconsistent
  results. Real code and longer contexts need separate evaluation.

## Network control

System curl sent six pairs using B's reasoning setting. Each pair opened a new
connection then reused it. Across six new connections, median DNS, TCP and TLS
times were 3, 130 and 168 ms. Median setup was 301 ms. Subtract DNS from cumulative
connect time for TCP and cumulative connect time from cumulative TLS time for TLS.

| Negotiated protocol | New connection, median ms | Reused, median ms |
|---|---:|---:|
| HTTP/1.1 | 1,074 | 615 |
| HTTP/2 | 1,038 | 550 |

Three pairs per protocol are insufficient to recommend changing transport.
All instrumented FCC requests used HTTP/1.1.

## Data and verification

- [Latency CSV](FCC-latency-20261221.csv) contains 225 rows. Select `main` (180)
  or `window2` (24) for the tables. Within each scenario, index 1, 4, 7 and so on
  starts a block. Separate groups cover setup (6), duplicate measurements after
  restart (3), parallel (6), short (3) and long (3). Empty cells mean unavailable.
- Times ending in `_ms` use milliseconds. `queue_ms` measures capacity acquisition,
  `busy` counts occupied slots at entry, and `attempts` counts outbound sends.
  `upstream_ms` spans send to last received chunk and includes connection setup.
  `relay_ms` spans first upstream text to first client text. On a retry, internal
  stage timestamps can refer to the final attempt. Exclude retries for residuals.
- [Network CSV](FCC-network-20261221.csv) uses seconds. `new_connections=0`
  indicates reuse. Start of transfer may precede visible text.
- Run `python3 reports/2026-12-21/summarize.py` from the repository root to
  recompute the tables offline. No API credentials or external packages are needed.
