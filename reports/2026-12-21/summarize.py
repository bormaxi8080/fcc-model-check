"""Recompute the 2026-12-21 tables offline. All printed timings are in ms."""
import csv
from collections import Counter
from decimal import Decimal, ROUND_HALF_UP
from math import ceil
from pathlib import Path
from statistics import median


def load(name):
    with Path(__file__).with_name(f"FCC-{name}-20261221.csv").open(newline="") as stream:
        return list(csv.DictReader(stream))


def rounded(value):
    return value.quantize(Decimal(1), rounding=ROUND_HALF_UP)


def mid(rows, field):
    return rounded(median(Decimal(r[field]) for r in rows))


latency = load("latency")
assert Counter(r["group"] for r in latency) == dict(
    main=180, window2=24, setup=6, restart=3, parallel=6, short=3, long=3
)
assert all(r["correct"] == "true" for r in latency)


def series(code, group="main"):
    rows = [r for r in latency if r["group"] == group and r["scenario"] == code]
    count = 30 if group == "main" else 12
    assert sorted(int(r["index"]) for r in rows) == list(range(1, count + 1))
    return rows


print("Scenario  Total  TTFT  P95")
for code in "ABCDEF":
    rows = series(code)
    times = sorted(Decimal(r["total_ms"]) for r in rows)
    print(code, rounded(median(times)), mid(rows, "ttft_ms") if code != "D" else "-",
          rounded(times[ceil(len(times) * 0.95) - 1]))

print("Scenario  First  Next  Queue  Next2s  Queue2s  Residual  Relay")
for code in "EF":
    rows = series(code)
    first = [r for r in rows if int(r["index"]) % 3 == 1]
    values = [mid(first, "total_ms")]
    for group in ("main", "window2"):
        rest = [r for r in series(code, group) if int(r["index"]) % 3 != 1]
        values.extend([mid(rest, "total_ms"), mid(rest, "queue_ms")])
    single = [r for r in rows if r["attempts"] == "1"]
    residual = [Decimal(r["total_ms"]) - Decimal(r["queue_ms"]) - Decimal(r["upstream_ms"])
                for r in single]
    print(code, *values, rounded(median(residual)), mid(single, "relay_ms"))

network = load("network")
assert len(network) == 12 and all(r["correct"] == "True" and r["status"] == "200" for r in network)
print("HTTP  New  Reused")
for proto in ("1.1", "2"):
    values = []
    for new in ("1", "0"):
        rows = [r for r in network if r["http"] == proto and r["new_connections"] == new]
        assert len(rows) == 3
        values.append(rounded(1000 * median(Decimal(r["total_s"]) for r in rows)))
    print(proto, *values)
cold = [r for r in network if r["new_connections"] == "1"]
dns = [Decimal(r["dns_s"]) for r in cold]
tcp = [Decimal(r["connect_cumulative_s"]) for r in cold]
tls = [Decimal(r["tls_cumulative_s"]) for r in cold]
print("DNS  TCP  TLS  Setup")
print(*(rounded(1000 * median(stage)) for stage in
        (dns, [b-a for a, b in zip(dns, tcp)], [b-a for a, b in zip(tcp, tls)], tls)))
