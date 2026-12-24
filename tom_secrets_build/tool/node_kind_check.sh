#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The node service (K-A, protocol.md 6.29) end to end in a throwaway kind
# cluster: the image IMAGE (ci.sh :node-image builds it) and a variant of
# it with another digest loaded into the cluster, a folder shared between
# this machine and the cluster's node at the same path (the server group's
# control location and the vaults), then tom_secrets_service's
# test/node_kind_test.dart: this machine's service approves the group with
# a Kubernetes E4 policy of kind's issuer, the chart's DaemonSet enrolls
# and becomes ready, pods read and are refused (K-A), mount through the CSI
# driver (K-B); then test/sidecar_kind_test.dart: the chart's sidecar
# example enrolls per pod and serves its application, its start timed, a
# member gone stale removed (K-C); then test/sync_kind_test.dart: the
# chart's sync controller writes labelled Secrets, a production secret only
# under the approvers' exception (K-D). The cluster and the folder
# are deleted at the end, red or green. Helm runs from its image
# (HELM_IMAGE); kind and kubectl from the PATH. Demo data only.
#
# Arguments: the tom_secrets_service package folder, the chart folder
# (tom_secrets_relay/deploy/helm/tom-secrets-server) and the image.
set -u

service="${1:?the tom_secrets_service folder}"
chart="${2:?the chart folder}"
image="${3:?the image}"
helm_image="${HELM_IMAGE:-alpine/helm:3.16.4}"
cluster="tsm-node-$$"
work="$(cd "$service" && pwd -P)/.dart_tool/node-kind-$$"
other="${image%:*}:other-$$"

cleanup() {
  # TSM_NODE_KIND_KEEP=1 keeps a red run's cluster for a look (deleted by
  # `kind delete cluster --name <cluster>`).
  if [ "${TSM_NODE_KIND_KEEP:-}" = 1 ] && [ "${status:-0}" -ne 0 ]; then
    echo "kept: kind cluster $cluster, KUBECONFIG=$work/kubeconfig"
    return
  fi
  kind delete cluster --name "$cluster" --kubeconfig "$work/kubeconfig" \
    >/dev/null 2>&1
  docker rmi "$other" >/dev/null 2>&1
  rm -rf "$work"
}
trap cleanup EXIT

mkdir -p "$work/share" || exit 1
share="$(cd "$work/share" && pwd -P)"

echo "== helm lint --strict, the node service rendered"
docker run --rm -v "$chart":/chart:ro "$helm_image" lint --strict /chart \
  || { echo "FAIL: helm lint"; exit 1; }

echo "== a variant of $image with another digest"
printf 'FROM %s\nLABEL org.tom.variant=other\n' "$image" \
  | docker build -q -t "$other" - >/dev/null \
  || { echo "FAIL: the variant image"; exit 1; }

echo "== kind cluster $cluster"
# The run's own kubeconfig: the user's current context stays as it is.
export KUBECONFIG="$work/kubeconfig"
cat > "$work/kind.yaml" <<KIND
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
    extraMounts:
      - hostPath: $share
        containerPath: $share
KIND
kind create cluster --name "$cluster" --config "$work/kind.yaml" \
  --kubeconfig "$KUBECONFIG" --wait 180s >/dev/null \
  || { echo "FAIL: kind create cluster"; exit 1; }
for i in "$image" "$other"; do
  kind load docker-image "$i" --name "$cluster" >/dev/null \
    || { echo "FAIL: kind load docker-image $i"; exit 1; }
done

echo "== the end-to-end test"
cd "$service" || exit 1
TSM_NODE_KIND_IMAGE="$image" TSM_NODE_KIND_OTHER_IMAGE="$other" \
  TSM_NODE_KIND_SHARE="$share" TSM_NODE_KIND_CHART="$chart" \
  HELM_IMAGE="$helm_image" \
  dart test test/node_kind_test.dart test/sidecar_kind_test.dart \
  test/sync_kind_test.dart -j 1 \
  --reporter expanded
status=$?
if [ "$status" -ne 0 ]; then
  kubectl -n tsm describe pod -l app.kubernetes.io/component=node-service \
    | tail -40
  kubectl -n tsm logs -l app.kubernetes.io/component=node-service --tail=80
  echo "== the node service's log"
  kubectl -n tsm exec ds/tsm-tom-secrets-server-node -- \
    tail -n 60 /var/lib/tsm/service.log
  kubectl -n apps-sc describe pod -l app.kubernetes.io/component=sidecar-example \
    | tail -40
  kubectl -n apps-sc logs -l app.kubernetes.io/component=sidecar-example \
    --all-containers --tail=60
  kubectl -n tsm-sync logs -l app.kubernetes.io/component=sync --tail=60
  echo "FAIL: the node service, the sidecar and the sync in kind"
  exit "$status"
fi
echo "PASS: the node service, the sidecar and the sync in kind"
