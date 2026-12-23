# Validation results

## Environment

- Kind cluster: `otel-trace`
- Kubernetes namespace: `otel-demo`
- Java: Spring Boot 3.4.12, OpenTelemetry Java Agent 2.3.0
- Go: OpenTelemetry Go 1.48.0, otelhttp 0.73.0
- Collector: opentelemetry-collector-contrib 0.143.0, two replicas

## Verified locally

| Check | Result |
|---|---|
| Go unit and race tests | PASS |
| Java Spring MVC tests | PASS |
| Java Agent SHA256 | PASS; matches the pinned 2.3.0 artifact |
| Collector official `validate` | PASS |
| Helm lint and rendered Kubernetes client dry-run | PASS |
| Shell and SLS parser tests | PASS |
| Java A → Go B → Go C success request | PASS; all three logs share one Trace ID |
| Java A → Go B → Go C error request | PASS; all three logs share a different Trace ID |
| Collector incoming-span metric | PASS |
| Spanmetrics `traces_span_metrics_calls_total` | PASS |
| One Collector replica | PASS; requests and Trace propagation continue |
| Zero Collector replicas | PASS; business request returns 200 without telemetry |
| Restore two Collector replicas | PASS |

The local verification commands are:

```bash
scripts/verify-local.sh
scripts/verify-resilience.sh
```

## Verified with real SLS

Real SLS delivery also passed using the existing `pt-tracing-test` Project and `pt-tracing-test-traces` Logstore:

| Check | Result |
|---|---|
| STS credential validation | PASS |
| SLS Trace Logstore read access | PASS |
| Actual Collector delivery to SLS | PASS |
| Success Trace contains `java-a`, `go-b`, and `go-c` | PASS |
| Success Trace has at least two cross-service Client/Server links | PASS |
| Success Trace has no Error span | PASS |
| Error Trace contains all three services and both links | PASS |
| Error Trace contains an Error span | PASS |

The end-to-end command is:

```bash
scripts/verify-sls.sh
```

Evidence is stored locally in `.run/sls-success-verification.json` and `.run/sls-error-verification.json`. The same success and error Traces were queried again and passed the complete validation.

The Kind cluster can be removed with `scripts/cleanup.sh` after verification. Credentials are stored only in the ignored `.run/sls.env` file and are not included in the Git index.

## Network caveat

Docker Desktop outbound networking is intermittent in the current host environment. A later request lost some Spans after repeated `i/o timeout` errors, although the complete Traces above were delivered and revalidated successfully. The verification script waits for complete service coverage and Client/Server links instead of accepting the first SLS row, so it can fail when the local network drops part of a Trace. This is a local network limitation, not an SLS permission or Trace-context failure.
