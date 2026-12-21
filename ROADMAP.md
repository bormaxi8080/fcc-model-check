# FCC performance research plan

The [latency study](reports/2026-12-21/README.md) identified provider admission
as a major source of delay for consecutive HAIKU calls. No change to live FCC
settings is part of this plan. Track execution in [TODO](TODO.md).

## 1. Compare admission limits under load

Verify the actual provider quota first. Skip or scale profiles that would exceed
it. Theoretical requests per minute (RPM) describe local pacing only.

| Profile | Max concurrency | Starts per window | Window in seconds | Nominal RPM |
|---|---:|---:|---:|---:|
| A · baseline | 1 | 1 | 5 | 12 |
| B · pilot | 1 | 1 | 2 | 30 |
| C | 2 | 1 | 2 | 30 |
| D | 2 | 2 | 4 | 30 |
| E | 3 | 3 | 6 | 30 |

Run isolated instances with matched models, inputs and reasoning. Rotate the
profile order, separate warm-up and measure sequential calls and bursts of two
and three. Include a sustained run across multiple windows. Count every attempt,
including timeouts and 429s. Stop on throttling and respect retry guidance.
Compare completion rate, queue time, TTFT, median, P95 and completed tasks per
minute. Prefer the simplest profile that improves throughput without increasing
failures or tail latency. Retain A if evidence is inconclusive.

## 2. Separate reasoning cost from queue time

Hold the selected admission profile constant. Repeat the following reasoning
matrix. Profile letters here refer only to reasoning. Record effective upstream
parameters, output tokens, tool correctness and timings by tier.

| Profile | FABLE | OPUS | SONNET | HAIKU |
|---|---|---|---|---|
| A | max | off | inherit | inherit |
| B | off | off | off | off |
| C | low | low | low | low |
| D | high | high | medium | off |
| E | max | high | low | off |

## 3. Check quality before recommending a configuration

Use 40 tasks, five each for Python, JavaScript, debugging, refactoring, review,
tool calls, multi-step tasks and long context. Run generated code in a disposable
sandbox without credentials, external network or access to working files.
Compare pass@1, tests passed, tokens and elapsed time per solved task.
Validate finalists with Claude Code on a disposable repository and compare
tool calls, corrections, loops and intervention rates. Include realistic source
files at several context lengths. Reject speed gains that reduce task success.

## 4. Validate alternatives and resilience

Shortlist primary and backup models per tier using the same tasks. Simulate
timeouts, 429, 5xx, malformed tools and empty responses locally. Check fallback
routes and recovery. Document quota assumptions, a rollback procedure and the
evidence for any proposed deployment separately.

## 5. Turn repeatable checks into product features

Design a versioned, redacted per-attempt export before adding comparisons.
Prototype latency diagnostics, rate-limit inspection and concurrency benchmarks.
Mark internal queue timing unavailable without instrumentation. Extend the
offline viewer to compare runs without uploading data. Proposed features are
not available CLI options. Update both manuals, examples and tests when shipped.
