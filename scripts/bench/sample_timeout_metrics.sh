#!/usr/bin/env bash
set -euo pipefail

URL="${URL:-http://host.docker.internal:3000/bench/timeout_metrics}"
DURATION="${DURATION:-60}"
INTERVAL="${INTERVAL:-1}"
OUT="${OUT:-timeout_metrics.csv}"
RETRIES="${RETRIES:-3}"
RUBY_IMAGE="${RUBY_IMAGE:-ruby:3.4}"

usage() {
  echo "Usage: $0 [--url URL] [--duration SECONDS] [--interval SECONDS] [--out PATH] [--retries N]"
  echo
  echo "Environment overrides:"
  echo "  URL, DURATION, INTERVAL, OUT, RETRIES, RUBY_IMAGE"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --url)
      URL="$2"
      shift 2
      ;;
    --duration)
      DURATION="$2"
      shift 2
      ;;
    --interval)
      INTERVAL="$2"
      shift 2
      ;;
    --out)
      OUT="$2"
      shift 2
      ;;
    --retries)
      RETRIES="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1"
      usage
      exit 1
      ;;
  esac
done

docker run --rm \
  -v "$(pwd):/app" \
  -w /app \
  "${RUBY_IMAGE}" \
  ruby scripts/bench/timeout_metrics_sampler.rb \
    --url "${URL}" \
    --duration "${DURATION}" \
    --interval "${INTERVAL}" \
    --out "${OUT}" \
    --retries "${RETRIES}"
