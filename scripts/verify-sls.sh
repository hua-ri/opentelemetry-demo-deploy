#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
require_commands kubectl curl jq aliyun python3
load_sls_env
mkdir -p "$ROOT_DIR/.run"

aliyun_auth=(
  --access-key-id "$SLS_ACCESS_KEY_ID"
  --access-key-secret "$SLS_ACCESS_KEY_SECRET"
  --region "${SLS_REGION:-cn-hangzhou}"
)
aliyun "${aliyun_auth[@]}" sts GetCallerIdentity >"$ROOT_DIR/.run/sts.json" || fail "Alibaba Cloud credentials are invalid or inactive"
"$ROOT_DIR/scripts/verify-local.sh"
# shellcheck disable=SC1091
source "$ROOT_DIR/.run/local-traces.env"

from="$(python3 -c 'import time; print(int(time.time()) - 7200)')"
to="$(python3 -c 'import time; print(int(time.time()) + 60)')"
cli_endpoint="${SLS_ENDPOINT#https://}"

query_trace() {
  local trace_id="$1"
  local output="$2"
  local mode="$3"
  local evidence="$4"
  local field attempt
  for attempt in $(seq 1 18); do
    for field in traceID traceId trace_id; do
      if aliyun "${aliyun_auth[@]}" sls GetLogs \
        --endpoint "$cli_endpoint" \
        --project "$SLS_PROJECT" \
        --logstore "$SLS_TRACES_LOGSTORE" \
        --from "$from" --to "$to" \
        --query "$field: $trace_id" --line 100 \
        >"$output" 2>"$ROOT_DIR/.run/sls-query-error.log"; then
        if PYTHONPATH="$ROOT_DIR/scripts" python3 "$ROOT_DIR/scripts/verify_sls.py" \
          "$output" "$trace_id" "$mode" "$evidence" \
          >"$ROOT_DIR/.run/sls-validation.log" 2>"$ROOT_DIR/.run/sls-validation-error.log"; then
          cat "$ROOT_DIR/.run/sls-validation.log"
          return 0
        fi
      fi
    done
    [[ "$attempt" -lt 18 ]] || fail "Trace $trace_id is missing or incomplete in SLS; see .run/sls-validation-error.log"
    sleep 10
  done
}

query_trace "$SUCCESS_TRACE_ID" "$ROOT_DIR/.run/sls-success.json" success "$ROOT_DIR/.run/sls-success-verification.json"
query_trace "$ERROR_TRACE_ID" "$ROOT_DIR/.run/sls-error.json" error "$ROOT_DIR/.run/sls-error-verification.json"
printf 'PASS: real SLS validation completed for success and error traces.\n'
