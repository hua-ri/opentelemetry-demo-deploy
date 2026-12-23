# Kind OpenTelemetry SLS Validation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build one Kind cluster where a Java Agent service calls two OpenTelemetry Go services and exports complete traces through a two-replica Collector to an isolated Alibaba Cloud SLS project.

**Architecture:** One configurable Java Spring Boot application and one configurable Go HTTP application form Java A → Go B → Go C. Both Go services share an image and use official OTLP/grpc and otelhttp libraries. A local Helm chart installs two Collector replicas, demo workloads, Services, and a separately injected SLS Secret; Kind uses the public SLS endpoint because it runs outside an Alibaba Cloud VPC.

**Tech Stack:** Go, Spring Boot, OpenTelemetry Java Agent 2.3.0, OpenTelemetry Go SDK, otelhttp, OpenTelemetry Collector Contrib, Helm, Kind, Docker, Alibaba Cloud SLS.

---

### Task 1: Repository and Go trace tests

**Files:**
- Create: `.gitignore`
- Create: `apps/go-demo/go.mod`
- Create: `apps/go-demo/main.go`
- Create: `apps/go-demo/main_test.go`

- [ ] **Step 1: Write failing Go tests**

Create table-driven `httptest` coverage for local success, downstream success, downstream error, and `X-Trace-Id` propagation. Use `sdk/trace/tracetest.NewSpanRecorder` to assert server/client parent relationships and `codes.Error` on downstream failures.

- [ ] **Step 2: Run tests before implementation**

Run: `cd apps/go-demo && go test ./...`
Expected: FAIL because `main.go` and its handler do not exist.

- [ ] **Step 3: Implement the configurable Go service**

Implement `PORT`, `SERVICE_NAME`, `DOWNSTREAM_URL`, `OTEL_EXPORTER_OTLP_ENDPOINT`, and `OTEL_SDK_DISABLED`. Initialize OTLP/grpc, TraceContext + Baggage, batch export, `otelhttp.NewHandler`, `otelhttp.NewTransport`, JSON logs containing `trace_id`/`span_id`, `X-Trace-Id`, graceful shutdown, and `/healthz`, `/success`, `/error`.

- [ ] **Step 4: Run tests and race detection**

Run: `cd apps/go-demo && go test -race ./...`
Expected: PASS for all handler and trace tests.

### Task 2: Java service and Docker images

**Files:**
- Create: `apps/java-demo/pom.xml`
- Create: `apps/java-demo/src/main/java/demo/DemoApplication.java`
- Create: `apps/java-demo/src/main/resources/application.properties`
- Create: `apps/java-demo/src/test/java/demo/DemoApplicationTests.java`
- Create: `apps/java-demo/Dockerfile`
- Create: `apps/go-demo/Dockerfile`

- [ ] **Step 1: Write failing Spring MVC tests**

Assert `/healthz` returns `UP`, `/success` returns 200 without a downstream, and `/error` returns 500 when the downstream returns 500.

- [ ] **Step 2: Run Maven tests before implementation**

Run: `cd apps/java-demo && JAVA_HOME=$(/usr/libexec/java_home -v 24) mvn test`
Expected: FAIL because the application and controller do not exist.

- [ ] **Step 3: Implement the Java service without OTel business code**

Use Spring Web and Java `HttpClient`. Configure service name and downstream through environment variables. Use the Java Agent for trace creation and agent MDC fields for `trace_id`/`span_id` console logs; do not add OpenTelemetry imports to application code.

- [ ] **Step 4: Run Java tests**

Run: `cd apps/java-demo && JAVA_HOME=$(/usr/libexec/java_home -v 24) mvn test`
Expected: PASS.

- [ ] **Step 5: Build both images**

Compile Go and Java on the host to avoid Docker-network dependency failures, then build runtime-only images. Download Java Agent 2.3.0 from its official GitHub release and verify the known SHA256 before copying it into the runtime image.

Run: `cd apps/go-demo && CGO_ENABLED=0 GOOS=linux GOARCH=$(go env GOARCH) go build -o go-demo-linux . && cd ../java-demo && mvn -q -B -s settings.xml package -DskipTests && docker build -t otel-demo-go:dev ../go-demo && docker build -t otel-demo-java:dev .`
Expected: both builds succeed and the Java image contains `/opt/otel/opentelemetry-javaagent.jar`.

### Task 3: Helm chart and Kind configuration

**Files:**
- Create: `deploy/charts/otel-demo/Chart.yaml`
- Create: `deploy/charts/otel-demo/values.yaml`
- Create: `deploy/charts/otel-demo/templates/collector-configmap.yaml`
- Create: `deploy/charts/otel-demo/templates/collector-deployment.yaml`
- Create: `deploy/charts/otel-demo/templates/collector-service.yaml`
- Create: `deploy/charts/otel-demo/templates/demo-deployments.yaml`
- Create: `deploy/kind.yaml`

- [ ] **Step 1: Define chart rendering tests**

Run: `helm lint deploy/charts/otel-demo && helm template otel-demo deploy/charts/otel-demo > .run/rendered.yaml`
Expected: initial run FAIL because the chart does not exist.

- [ ] **Step 2: Implement the chart**

Render a two-replica Collector with OTLP 4317/4318, self-metrics 8888, spanmetrics 9464, memory limiter, batch, resource labels, SLS traces/metrics exporters, retries, and health checks. Reference `otel-demo-sls` only by name. Install Java A, Go B, and Go C with the required downstream URLs and environment variables. Expose Java A on NodePort 30080.

- [ ] **Step 3: Validate rendered resources**

Run: `helm lint deploy/charts/otel-demo && helm template otel-demo deploy/charts/otel-demo > .run/rendered.yaml && kubectl apply --dry-run=client --validate=false -f .run/rendered.yaml`
Expected: all resources render and client dry-run succeeds.

### Task 4: Automated Kind lifecycle and local checks

**Files:**
- Create: `scripts/common.sh`
- Create: `scripts/bootstrap.sh`
- Create: `scripts/verify-local.sh`
- Create: `scripts/verify-sls.sh`
- Create: `scripts/cleanup.sh`

- [ ] **Step 1: Add shell syntax checks**

Run: `bash -n scripts/*.sh`
Expected: initial run FAIL because scripts do not exist.

- [ ] **Step 2: Implement lifecycle scripts**

Use a fixed `.run/kubeconfig`, build/load images, create the `otel-demo` namespace and SLS Secret from `.run/sls.env`, install the chart, wait for readiness, and never print Secret values. Cleanup deletes only the `otel-trace` Kind cluster and generated kubeconfig.

- [ ] **Step 3: Verify application behavior**

Run: `scripts/verify-local.sh`
Expected: health checks pass; success returns 200; error returns 500; Java and Go logs expose matching Trace IDs for each request; Collector reports accepted spans.

- [ ] **Step 4: Verify shell syntax**

Run: `bash -n scripts/*.sh`
Expected: PASS.

### Task 5: Real SLS validation

**Files:**
- Create: `.run/sls.env` (local only, supplied securely)
- Create: `.run/sls-verification.json` (generated evidence)

- [ ] **Step 1: Validate SLS credentials without printing them**

Run: source `.run/sls.env` in the script and call Alibaba Cloud STS GetCallerIdentity. Expected: account identity returned; stop on inactive or unauthorized credentials.

- [ ] **Step 2: Run end-to-end SLS verification**

Run: `scripts/verify-sls.sh`
Expected: success and error requests complete; SLS returns one Trace containing `java-a`, `go-b`, and `go-c`; client/server parent IDs form one tree; the error request has an Error span; exporter send-failure count does not increase unexpectedly.

- [ ] **Step 3: Verify failure behavior**

Scale Collector to one replica and repeat a request, then scale to zero and repeat another. Expected: business requests remain successful; one-replica traces reach SLS; zero-replica requests lose telemetry without affecting application responses. Restore two replicas afterward.

### Task 6: Usage documentation and final checks

**Files:**
- Create: `README.md`

- [ ] **Step 1: Document prerequisites, SLS environment keys, bootstrap, query, verification, and cleanup**

Do not include real credentials or real Trace authentication tokens. Explain that public SLS is used because Kind is external to the VPC.

- [ ] **Step 2: Run final local verification**

Run: `go test -race ./...`, Maven tests, `helm lint`, `bash -n scripts/*.sh`, and `scripts/verify-local.sh`.
Expected: all local checks pass.

- [ ] **Step 3: Run final SLS verification**

Run: `scripts/verify-sls.sh`
Expected: PASS with Java A → Go B → Go C, error status, and SLS evidence. Do not claim completion if valid SLS credentials or network access remain unavailable.
