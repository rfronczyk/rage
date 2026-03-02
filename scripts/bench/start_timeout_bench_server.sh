#!/usr/bin/env bash
set -euo pipefail

IMPL="${IMPL:-original}"
PORT="${PORT:-3000}"
CONTAINER_NAME="${CONTAINER_NAME:-rage-timeout-bench}"
RUBY_IMAGE="${RUBY_IMAGE:-ruby:3.4}"

usage() {
  echo "Usage: $0 [--impl IMPL] [--port PORT] [--name CONTAINER_NAME]"
  echo
  echo "Examples:"
  echo "  $0 --impl original"
  echo "  $0 --impl interval_cleanup --port 3101 --name rage-timeout-bench-i1"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --impl)
      IMPL="$2"
      shift 2
      ;;
    --port)
      PORT="$2"
      shift 2
      ;;
    --name)
      CONTAINER_NAME="$2"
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

case "${IMPL}" in
  original|interval_cleanup|on_demand_cleanup)
    ;;
  *)
    echo "Unsupported implementation: ${IMPL}"
    echo "Allowed values: original, interval_cleanup, on_demand_cleanup"
    exit 1
    ;;
esac

docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true

echo "Starting Docker container '${CONTAINER_NAME}' (impl=${IMPL}, port=${PORT})..."
echo "This can take several seconds (longer on first run while dependencies are installed)."

docker run -d \
  --name "${CONTAINER_NAME}" \
  -p "${PORT}:3000" \
  -e "RAGE_FIBER_SCHEDULER_IMPL=${IMPL}" \
  -v "$(pwd):/app" \
  -w /app \
  "${RUBY_IMAGE}" \
  bash -lc "gem build -o rage-local.gem && gem install rage-local.gem --no-document && cd spec/integration/test_app && bundle install && bundle exec rage s -p 3000 -b 0.0.0.0" >/dev/null

ready=0
for _ in $(seq 1 180); do
  if curl -fsS --max-time 1 "http://127.0.0.1:${PORT}/bench/timeout_metrics" >/dev/null 2>&1; then
    ready=1
    break
  fi

  if [[ "$(docker inspect -f '{{.State.Running}}' "${CONTAINER_NAME}" 2>/dev/null || true)" != "true" ]]; then
    echo "Container ${CONTAINER_NAME} exited during startup."
    docker logs "${CONTAINER_NAME}" || true
    exit 1
  fi

  sleep 1
done

if [[ "${ready}" -ne 1 ]]; then
  echo "Container ${CONTAINER_NAME} did not become ready in time."
  docker logs "${CONTAINER_NAME}" || true
  exit 1
fi

echo "Started ${CONTAINER_NAME} on http://127.0.0.1:${PORT} (impl=${IMPL})"
echo "Health check: curl -sS http://127.0.0.1:${PORT}/bench/timeout_metrics"
echo "Logs: docker logs -f ${CONTAINER_NAME}"
echo "Stop: docker stop ${CONTAINER_NAME}"
