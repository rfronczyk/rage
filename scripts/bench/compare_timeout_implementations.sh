#!/usr/bin/env bash
set -euo pipefail

CONCURRENCY="${CONCURRENCY:-120}"
LOAD_DURATION="${LOAD_DURATION:-45}"
METRICS_DURATION="${METRICS_DURATION:-45}"
METRICS_INTERVAL="${METRICS_INTERVAL:-1}"
SCENARIO="${SCENARIO:-mixed}"
RUBY_IMAGE="${RUBY_IMAGE:-ruby:3.4}"

OUT_DIR="${OUT_DIR:-timeout-impl-compare-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "${OUT_DIR}"

implementations=("original" "interval_cleanup" "on_demand_cleanup")
ports=(3101 3102 3103)

echo "Output directory: ${OUT_DIR}"
echo "Scenario=${SCENARIO} Concurrency=${CONCURRENCY} LoadDuration=${LOAD_DURATION}s"

for i in "${!implementations[@]}"; do
  impl="${implementations[$i]}"
  port="${ports[$i]}"
  container_name="rage-timeout-bench-${impl}-$$"

  echo
  echo "==> Starting ${impl} on port ${port}"

  RUBY_IMAGE="${RUBY_IMAGE}" scripts/bench/start_timeout_bench_server.sh \
    --impl "${impl}" \
    --port "${port}" \
    --name "${container_name}" >/dev/null

  echo "==> Running metrics sampler for ${impl}"
  RUBY_IMAGE="${RUBY_IMAGE}" scripts/bench/sample_timeout_metrics.sh \
    --url "http://host.docker.internal:${port}/bench/timeout_metrics" \
    --duration "${METRICS_DURATION}" \
    --interval "${METRICS_INTERVAL}" \
    --out "${OUT_DIR}/${impl}_metrics.csv" \
    --retries 5 > "${OUT_DIR}/${impl}_sampler.log" 2>&1 &
  sampler_pid=$!

  echo "==> Running load for ${impl}"
  HOST=host.docker.internal PORT="${port}" CONCURRENCY="${CONCURRENCY}" DURATION="${LOAD_DURATION}s" \
    scripts/bench/run_timeout_bench.sh "${SCENARIO}" | tee "${OUT_DIR}/${impl}_oha.txt"

  wait "${sampler_pid}" || true

  curl -sS --max-time 2 "http://127.0.0.1:${port}/bench/timeout_metrics" > "${OUT_DIR}/${impl}_final_metrics.json" || true
  docker logs "${container_name}" > "${OUT_DIR}/${impl}_server.log" 2>&1 || true
  docker rm -f "${container_name}" >/dev/null || true
done

ruby - "${OUT_DIR}" <<'RUBY'
require "csv"
out_dir = ARGV[0]
impls = %w[original interval_cleanup on_demand_cleanup]

def parse_oha(path)
  text = File.read(path)
  {
    success_rate: text[/Success rate:\s*([0-9.]+)%/, 1]&.to_f,
    req_per_sec: text[/Requests\/sec:\s*([0-9.]+)/, 1]&.to_f,
    status_200: text[/\[\s*200\]\s+([0-9]+) responses/, 1]&.to_i,
    status_408: text[/\[\s*408\]\s+([0-9]+) responses/, 1]&.to_i
  }
end

puts
puts "Implementation comparison"
headers = [
  "Implementation",
  "Success %",
  "Req/s",
  "HTTP 200",
  "HTTP 408",
  "Max RSS (KB)",
  "Max Pending",
  "Peak Pending"
]

rows = impls.map do |impl|
  oha = parse_oha(File.join(out_dir, "#{impl}_oha.txt"))
  rows = CSV.read(File.join(out_dir, "#{impl}_metrics.csv"), headers: true)
  max_rss = rows.map { |r| r["rss_kb"].to_i }.max
  max_pending = rows.map { |r| r["pending_timeouts"].to_i }.max
  max_pending_peak = rows.map { |r| r["pending_timeouts_peak"].to_i }.max

  [
    impl,
    format("%.2f", oha[:success_rate] || 0.0),
    format("%.2f", oha[:req_per_sec] || 0.0),
    (oha[:status_200] || 0).to_s,
    (oha[:status_408] || 0).to_s,
    (max_rss || 0).to_s,
    (max_pending || 0).to_s,
    (max_pending_peak || 0).to_s
  ]
end

widths = headers.each_index.map do |i|
  ([headers[i]] + rows.map { |r| r[i] }).map(&:length).max
end

separator = "+" + widths.map { |w| "-" * (w + 2) }.join("+") + "+"

print_row = lambda do |cells|
  puts "| " + cells.each_with_index.map { |cell, i| cell.ljust(widths[i]) }.join(" | ") + " |"
end

puts separator
print_row.call(headers)
puts separator
rows.each { |row| print_row.call(row) }
puts separator
RUBY

echo
echo "Raw artifacts saved to: ${OUT_DIR}"
