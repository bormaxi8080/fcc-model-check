# TODO

See the [research plan](ROADMAP.md) for the test matrices and decision criteria.

## Completed

- [x] Measure six direct and FCC scenarios with 30 completed responses each.
- [x] Isolate capacity waiting, upstream time and first-text relay.
- [x] Check connection reuse, HTTP versions, parallel calls and context length.
- [x] Pilot a two-second window on temporary instances and publish the
  [report, timing data and offline calculation](reports/2026-12-21/README.md).

## Next experiment

- [ ] Confirm account quota, shared traffic and safe test budget.
- [ ] Run isolated admission profiles A–E for sequential, burst and sustained workloads.
- [ ] Save every attempt, including failures, backoff and retries. Separate warm-up.
- [ ] Publish per-profile queue, TTFT, P50, P95, throughput and failure counts.
- [ ] Select a candidate only after checking throttling and stability against A.

## Follow-up

- [ ] Repeat reasoning profiles A–E with fixed admission limits across all four tiers.
- [ ] Build the 40-task coding benchmark and score correctness in a sandbox.
- [ ] Validate finalists in disposable Claude Code sessions with realistic context.
- [ ] Compare backup models and test failover with simulated provider failures.
- [ ] Write a deployment recommendation and rollback checklist before any live change.
- [ ] Specify sanitized per-attempt exports and offline regression comparisons.
- [ ] Prototype CLI diagnostics for latency, limits and concurrency with loopback tests.
- [ ] Add local report comparisons to the site and document privacy boundaries.
