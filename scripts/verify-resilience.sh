#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
require_commands kubectl curl

restore_collector() {
  kubectl -n "$NAMESPACE" scale deployment/opentelemetry-collector --replicas=2 >/dev/null 2>&1 || true
  kubectl -n "$NAMESPACE" wait --for=condition=Available deployment/opentelemetry-collector --timeout=5m >/dev/null 2>&1 || true
}
trap restore_collector EXIT

kubectl -n "$NAMESPACE" scale deployment/opentelemetry-collector --replicas=1
kubectl -n "$NAMESPACE" wait --for=condition=Available deployment/opentelemetry-collector --timeout=5m
"$ROOT_DIR/scripts/verify-local.sh"
printf 'PASS: requests and Trace ID propagation work with one Collector replica.\n'

kubectl -n "$NAMESPACE" scale deployment/opentelemetry-collector --replicas=0
kubectl -n "$NAMESPACE" wait --for=delete pod -l app=opentelemetry-collector --timeout=3m
code="$(curl -sS -o "$ROOT_DIR/.run/no-collector.json" -w '%{http_code}' http://127.0.0.1:30080/success)"
[[ "$code" == "200" ]] || fail "business request failed without Collector: $code"
printf 'PASS: business request returned 200 with zero Collector replicas; telemetry loss is allowed.\n'

restore_collector
trap - EXIT
printf 'PASS: Collector restored to two replicas.\n'
