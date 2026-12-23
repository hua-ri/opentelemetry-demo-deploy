#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
require_commands kind
kind delete cluster --name "$CLUSTER_NAME" --kubeconfig "$KUBECONFIG"
rm -f -- "$KUBECONFIG"
printf 'Deleted only the %s Kind cluster and its generated kubeconfig.\n' "$CLUSTER_NAME"
