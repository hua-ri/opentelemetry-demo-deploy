#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
require_commands docker kind kubectl helm curl go mvn
load_sls_env
mkdir -p "$ROOT_DIR/.run"

(
  cd "$ROOT_DIR/apps/go-demo"
  CGO_ENABLED=0 GOOS=linux GOARCH="$(go env GOARCH)" go build -trimpath -o go-demo-linux .
)
if [[ -z "${JAVA_HOME:-}" && -x /usr/libexec/java_home ]]; then
  export JAVA_HOME="$(/usr/libexec/java_home)"
fi
(
  cd "$ROOT_DIR/apps/java-demo"
  mvn -q -B -s settings.xml package -DskipTests
  if [[ ! -f opentelemetry-javaagent.jar ]]; then
    curl -fsSL 'https://github.com/open-telemetry/opentelemetry-java-instrumentation/releases/download/v2.3.0/opentelemetry-javaagent.jar' -o opentelemetry-javaagent.jar
  fi
  if command -v shasum >/dev/null 2>&1; then
    echo '4ccca7d6912d84adf017e51b20530e29a5567a50384527f5df2a5356d9b38b38  opentelemetry-javaagent.jar' | shasum -a 256 -c -
  else
    echo '4ccca7d6912d84adf017e51b20530e29a5567a50384527f5df2a5356d9b38b38  opentelemetry-javaagent.jar' | sha256sum -c -
  fi
)

docker build -t otel-demo-go:dev "$ROOT_DIR/apps/go-demo"
docker build -t otel-demo-java:dev "$ROOT_DIR/apps/java-demo"

if ! kind get clusters | grep -qx "$CLUSTER_NAME"; then
  kind create cluster --config "$ROOT_DIR/deploy/kind.yaml" --kubeconfig "$KUBECONFIG" \
    --image "${KIND_NODE_IMAGE:-m.daocloud.io/docker.io/kindest/node:v1.31.2}"
fi

kind load docker-image --name "$CLUSTER_NAME" --nodes "$CLUSTER_NAME-control-plane" otel-demo-go:dev otel-demo-java:dev

kubectl get namespace "$NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$NAMESPACE"
kubectl -n "$NAMESPACE" create secret generic otel-demo-sls \
  --from-env-file="$ROOT_DIR/.run/sls.env" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null

helm upgrade --install otel-demo "$ROOT_DIR/deploy/charts/otel-demo" \
  --namespace "$NAMESPACE" --create-namespace \
  --set clusterName="$CLUSTER_NAME" \
  --set sls.endpoint="$SLS_ENDPOINT" \
  --set sls.project="$SLS_PROJECT" \
  --set sls.tracesLogstore="$SLS_TRACES_LOGSTORE" \
  --set sls.metricsLogstore="$SLS_METRICS_LOGSTORE"

kubectl -n "$NAMESPACE" wait --for=condition=Available deployment --all --timeout=8m
"$ROOT_DIR/scripts/verify-local.sh"
