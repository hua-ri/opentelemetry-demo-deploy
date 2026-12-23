# Kind OpenTelemetry → SLS validation

Repository: <https://github.com/hua-ri/opentelemetry-demo-deploy>

This demo validates a real Java A → Go B → Go C trace through a two-replica OpenTelemetry Collector to Alibaba Cloud SLS. Java uses only the OpenTelemetry Java Agent; Go uses the official SDK and `otelhttp`.

## Prerequisites

- Docker, Kind, kubectl, Helm, jq, curl
- Go 1.26 or newer for local Go tests
- JDK 17 or newer and Maven for local Java tests
- Python 3
- Alibaba Cloud CLI for SLS verification
- An isolated SLS Project, Trace Logstore, Metrics Logstore, and least-privilege test credentials

The default names are:

```text
Project: pt-tracing-kind-test
Trace Logstore: pt-tracing-kind-test-traces
Metrics Logstore: pt-tracing-kind-test-metrics
```

Kind is outside the Alibaba Cloud VPC, so the default configuration uses the public HTTPS SLS Endpoint `https://cn-hangzhou.log.aliyuncs.com`. ACK clusters should use the appropriate internal HTTPS Endpoint instead.

## Configure credentials

Create the SLS Project and two Logstores first. Then create a local-only credential file:

```bash
mkdir -p .run
cp deploy/sls.env.example .run/sls.env
chmod 600 .run/sls.env
```

Edit `.run/sls.env` and replace every placeholder with the test credentials and actual SLS resource names. `.run/` is ignored by Git. Do not put credentials in Helm values, ConfigMaps, documentation, or chat messages.

## Start

```bash
scripts/bootstrap.sh
```

The script compiles Go and Java on the host, verifies the Java Agent SHA256, builds runtime-only application images, creates only the `otel-trace` Kind cluster, loads the images, creates the `otel-demo-sls` Secret, installs the Helm chart, waits for all Deployments, and runs local verification. Host compilation avoids external Go/Maven dependency downloads inside Docker; the runtime images still contain the compiled Linux applications. Set `KIND_NODE_IMAGE` if a different Kind node registry mirror is needed.

The Java entrypoint is:

```text
http://127.0.0.1:30080/success
http://127.0.0.1:30080/error
```

## Local verification

```bash
scripts/verify-local.sh
```

This checks:

- `/success` returns 200 and `/error` returns 500;
- Java A, Go B, and Go C logs contain the same Trace ID for each request;
- success and error requests use different Trace IDs;
- Collector self-metrics expose accepted spans;
- the spanmetrics endpoint exposes `calls_total`.

The generated Trace IDs are saved in `.run/local-traces.env`.

## Real SLS verification

```bash
scripts/verify-sls.sh
```

The script first validates the credentials with STS, generates fresh success and error requests, queries the Trace Logstore, and validates:

- `java-a`, `go-b`, and `go-c` occur in the same Trace;
- at least two cross-service Client/Server parent links exist;
- the success Trace has no Error span;
- the error Trace contains an Error span.

Evidence is written to `.run/sls-success-verification.json` and `.run/sls-error-verification.json`. A running Collector or ready Pods alone do not prove this validation passed.

## Failure behavior

```bash
scripts/verify-resilience.sh
```

This verifies one-replica requests and Trace propagation, then scales Collector to zero and requires the business request to return 200. Telemetry loss is allowed during the zero-replica test. The script restores two replicas on success, failure, or interruption.

## Unit and configuration tests

```bash
cd apps/go-demo && go test -race ./...

cd ../java-demo
export JAVA_HOME="$(/usr/libexec/java_home -v 24)"
mvn -q test

cd ../..
helm lint deploy/charts/otel-demo
helm template otel-demo deploy/charts/otel-demo --namespace otel-demo > .run/rendered.yaml
kubectl apply --dry-run=client --validate=false -f .run/rendered.yaml
bash -n scripts/*.sh
python3 -m unittest discover -s scripts -p '*_test.py'
```

## Verification status

See [docs/validation-results.md](docs/validation-results.md) for the checks that passed locally and the real SLS checks that remain pending.

## Cleanup

**Warning: this permanently deletes the `otel-trace` Kind cluster and its test data.**

```bash
scripts/cleanup.sh
```

The script does not delete the default kubeconfig, SLS Project, SLS Logstores, local source code, or `.run` evidence other than the generated Kind kubeconfig.
