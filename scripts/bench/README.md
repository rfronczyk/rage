# Timeout Benchmark Harness

This guide shows how to benchmark timeout behavior for scheduler implementations:

- `original`
- `interval_cleanup`
- `on_demand_cleanup`

The benchmark app exposes:

- `GET /bench/timeout?timeout=0.05&work=0.08` (load target)
- `GET /bench/timeout_metrics` (memory/GC/scheduler metrics)

## Prerequisites

- Docker
- Run commands from repository root

## Quick full comparison (all implementations)

Run this when you want a one-command comparison:

```bash
scripts/bench/compare_timeout_implementations.sh
```

It starts each implementation in Docker, runs load, optionally samples metrics during load, and prints a final CSV-like summary. Artifacts are written to a local directory:

- `timeout-impl-compare-YYYYMMDD-HHMMSS/`

## Manual flow (one implementation at a time)

Use this flow when you want full control over load/metrics runs.

### 1) Start benchmark server (pick implementation)

Choose one of: `original`, `interval_cleanup`, `on_demand_cleanup`.

```bash
scripts/bench/start_timeout_bench_server.sh --impl original
```

Examples:

```bash
scripts/bench/start_timeout_bench_server.sh --impl interval_cleanup
scripts/bench/start_timeout_bench_server.sh --impl on_demand_cleanup --port 3101 --name rage-timeout-bench-odc
```

Wait until it is ready (or use the health check printed by the script):

```bash
curl -sS "http://127.0.0.1:3000/bench/timeout_metrics"
```

### 2) Run load benchmark

Timeout-heavy scenario:

```bash
HOST=host.docker.internal PORT=3000 scripts/bench/run_timeout_bench.sh mixed
```

Timeout-heavy with live `oha` progress view:

```bash
HOST=host.docker.internal PORT=3000 scripts/bench/run_timeout_bench.sh --visual mixed
```

Other scenarios:

```bash
HOST=host.docker.internal PORT=3000 scripts/bench/run_timeout_bench.sh success
HOST=host.docker.internal PORT=3000 scripts/bench/run_timeout_bench.sh timeout
```

`mixed` runs in a single `oha` pass using weighted URLs (success:timeout = 8:2).

Optional load tuning:

```bash
HOST=host.docker.internal PORT=3000 CONCURRENCY=400 DURATION=60s scripts/bench/run_timeout_bench.sh mixed
```

### 3) Optional: collect memory and GC metrics during load

Run sampler in parallel with load:

```bash
scripts/bench/sample_timeout_metrics.sh --out timeout_metrics_original.csv
```

The CSV includes RSS, GC counters, and scheduler timeout stats.

Common overrides:

```bash
scripts/bench/sample_timeout_metrics.sh --duration 90 --interval 0.5 --out timeout_metrics_long.csv
```

### 4) Stop server

```bash
docker stop rage-timeout-bench
```

Repeat steps 1-4 for each implementation you want to compare.

## Comparing branches

1. Run the same benchmark flow on baseline branch.
2. Run it again on candidate branch.
3. Compare:
   - `oha` output: throughput, latency percentiles, status distribution.
   - metrics CSV: RSS trend, major/minor GC counts, `old_objects`, `heap_live_slots`.
