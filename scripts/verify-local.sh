#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
require_commands kubectl curl jq
mkdir -p "$ROOT_DIR/.run"

base_url="${DEMO_URL:-http://127.0.0.1:30080}"
for attempt in $(seq 1 60); do
  if curl -fsS --max-time 3 "$base_url/healthz" >/dev/null 2>&1; then
    break
  fi
  [[ "$attempt" -lt 60 ]] || fail "Java demo is not reachable at $base_url"
  sleep 3
done

latest_trace() {
  local deployment="$1"
  kubectl -n "$NAMESPACE" logs "deployment/$deployment" --since=10m 2>/dev/null |
    grep -oE '[a-f0-9]{32}' | tail -1 || true
}

success_code="$(curl -sS -o "$ROOT_DIR/.run/success.json" -w '%{http_code}' "$base_url/success")"
[[ "$success_code" == "200" ]] || fail "success endpoint returned $success_code"
sleep 2
success_java="$(latest_trace java-a)"
success_b="$(latest_trace go-b)"
success_c="$(latest_trace go-c)"
[[ -n "$success_java" ]] || fail "java-a has no trace_id in logs"
[[ "$success_java" == "$success_b" && "$success_b" == "$success_c" ]] ||
  fail "success Trace IDs differ: java=$success_java go-b=$success_b go-c=$success_c"

error_code="$(curl -sS -o "$ROOT_DIR/.run/error.json" -w '%{http_code}' "$base_url/error")"
[[ "$error_code" == "500" ]] || fail "error endpoint returned $error_code"
sleep 2
error_java="$(latest_trace java-a)"
error_b="$(latest_trace go-b)"
error_c="$(latest_trace go-c)"
[[ -n "$error_java" ]] || fail "java-a has no error trace_id"
[[ "$error_java" == "$error_b" && "$error_b" == "$error_c" ]] ||
  fail "error Trace IDs differ: java=$error_java go-b=$error_b go-c=$error_c"
[[ "$error_java" != "$success_java" ]] || fail "success and error unexpectedly share one Trace ID"

pf_pid=""
trap 'kill "${pf_pid:-}" 2>/dev/null || true' EXIT
metrics_ready=false
for attempt in $(seq 1 30); do
  rm -f "$ROOT_DIR/.run/collector-metrics-"*.txt "$ROOT_DIR/.run/spanmetrics-"*.txt
  for pod in $(kubectl -n "$NAMESPACE" get pods -l app=opentelemetry-collector -o name); do
    pod_name="${pod##*/}"
    kubectl -n "$NAMESPACE" port-forward "$pod" 18888:8888 19464:9464 \
      >"$ROOT_DIR/.run/collector-port-forward.log" 2>&1 &
    pf_pid=$!
    sleep 2
    curl -fsS --max-time 10 http://127.0.0.1:18888/metrics >"$ROOT_DIR/.run/collector-metrics-$pod_name.txt"
    curl -fsS --max-time 10 http://127.0.0.1:19464/metrics >"$ROOT_DIR/.run/spanmetrics-$pod_name.txt"
    kill "$pf_pid" 2>/dev/null || true
    wait "$pf_pid" 2>/dev/null || true
    pf_pid=""
  done
  cat "$ROOT_DIR/.run/collector-metrics-"*.txt >"$ROOT_DIR/.run/collector-metrics.txt"
  cat "$ROOT_DIR/.run/spanmetrics-"*.txt >"$ROOT_DIR/.run/spanmetrics.txt"
  if grep -q 'otelcol_processor_incoming_items_total{otel_signal="traces"' "$ROOT_DIR/.run/collector-metrics.txt" &&
    grep -q 'traces_span_metrics_calls_total' "$ROOT_DIR/.run/spanmetrics.txt"; then
    metrics_ready=true
    break
  fi
  sleep 2
done
[[ "$metrics_ready" == "true" ]] || fail "Collector incoming spans or spanmetrics are missing after 60 seconds"

cat >"$ROOT_DIR/.run/local-traces.env" <<EOF
SUCCESS_TRACE_ID=$success_java
ERROR_TRACE_ID=$error_java
EOF
printf 'PASS: success and error requests share Trace IDs across java-a, go-b, and go-c.\n'
printf 'SUCCESS_TRACE_ID=%s\nERROR_TRACE_ID=%s\n' "$success_java" "$error_java"
printf 'PASS: Collector self-metrics and spanmetrics are available.\n'
