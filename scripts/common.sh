#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export KUBECONFIG="$ROOT_DIR/.run/kubeconfig"
CLUSTER_NAME="otel-trace"
NAMESPACE="otel-demo"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

require_commands() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || fail "$cmd is required"
  done
}

load_sls_env() {
  local file="$ROOT_DIR/.run/sls.env"
  [[ -f "$file" ]] || fail "create $file from deploy/sls.env.example with valid test credentials"
  set -a
  # shellcheck disable=SC1090
  source "$file"
  set +a
  : "${SLS_ACCESS_KEY_ID:?missing SLS_ACCESS_KEY_ID}"
  : "${SLS_ACCESS_KEY_SECRET:?missing SLS_ACCESS_KEY_SECRET}"
  : "${SLS_ENDPOINT:?missing SLS_ENDPOINT}"
  : "${SLS_PROJECT:?missing SLS_PROJECT}"
  : "${SLS_TRACES_LOGSTORE:?missing SLS_TRACES_LOGSTORE}"
  : "${SLS_METRICS_LOGSTORE:?missing SLS_METRICS_LOGSTORE}"
  export ALIBABA_CLOUD_ACCESS_KEY_ID="${ALIBABA_CLOUD_ACCESS_KEY_ID:-$SLS_ACCESS_KEY_ID}"
  export ALIBABA_CLOUD_ACCESS_KEY_SECRET="${ALIBABA_CLOUD_ACCESS_KEY_SECRET:-$SLS_ACCESS_KEY_SECRET}"
  export ALIBABA_CLOUD_REGION_ID="${SLS_REGION:-cn-hangzhou}"
}
