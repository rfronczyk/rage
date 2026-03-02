#!/usr/bin/env bash
set -euo pipefail

VISUAL=0
SCENARIO=""

usage() {
  echo "Usage: $0 [--visual] [success|timeout|mixed]"
  echo
  echo "Options:"
  echo "  --visual, -v   Run oha in interactive TTY mode (live progress view)"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --visual|-v)
      VISUAL=1
      shift
      ;;
    success|timeout|mixed)
      SCENARIO="$1"
      shift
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

SCENARIO="${SCENARIO:-success}"
HOST="${HOST:-host.docker.internal}"
PORT="${PORT:-3000}"
CONCURRENCY="${CONCURRENCY:-400}"
DURATION="${DURATION:-60s}"
MIXED_URL_FILE=""
QUERY=""

case "$SCENARIO" in
  success)
    QUERY="timeout=0.5&work=0.02"
    ;;
  timeout)
    QUERY="timeout=0.05&work=0.08"
    ;;
  mixed)
    success_query="timeout=0.5&work=0.02"
    timeout_query="timeout=0.05&work=0.08"
    MIXED_URL_FILE=".oha_mixed_urls_${PORT}_$$.txt"
    {
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${success_query}"
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${success_query}"
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${success_query}"
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${success_query}"
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${success_query}"
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${success_query}"
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${success_query}"
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${success_query}"
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${timeout_query}"
      printf "http://%s:%s/bench/timeout?%s\n" "${HOST}" "${PORT}" "${timeout_query}"
    } > "${MIXED_URL_FILE}"
    trap '[[ -n "${MIXED_URL_FILE}" ]] && rm -f "${MIXED_URL_FILE}"' EXIT
    ;;
  *)
    echo "Unknown scenario: $SCENARIO"
    echo "Usage: $0 [success|timeout|mixed]"
    exit 1
    ;;
esac

URL=""
if [[ "${SCENARIO}" != "mixed" ]]; then
  URL="http://${HOST}:${PORT}/bench/timeout?${QUERY}"
fi

docker_tty_flags=()
if [[ "${VISUAL}" -eq 1 ]]; then
  if [[ -t 0 && -t 1 ]]; then
    docker_tty_flags=(-it)
  else
    echo "Warning: --visual requested, but no interactive TTY is available. Running in normal mode." >&2
  fi
fi

if [[ "${SCENARIO}" == "mixed" ]]; then
  echo "Running mixed scenario in one pass (success:timeout = 8:2)..."
  docker run "${docker_tty_flags[@]}" --rm \
    -v "$(pwd):/work" \
    -w /work \
    ghcr.io/hatoo/oha:latest \
    -z "${DURATION}" \
    -c "${CONCURRENCY}" \
    --latency-correction \
    --urls-from-file \
    "${MIXED_URL_FILE}"
else
  docker run "${docker_tty_flags[@]}" --rm ghcr.io/hatoo/oha:latest \
    -z "${DURATION}" \
    -c "${CONCURRENCY}" \
    --latency-correction \
    "${URL}"
fi
