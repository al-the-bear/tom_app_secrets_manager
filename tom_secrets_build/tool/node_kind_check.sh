#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The node service (K-A, protocol.md 6.29) end to end in a throwaway kind
# cluster: the image IMAGE (buildkit :pipeline ci -- :node-image builds it) and a variant of
# it with another digest loaded into the cluster, a folder shared between
# this machine and the cluster's node at the same path (the server group's
# control location and the vaults), then tom_secrets_service's
# test/node_kind_test.dart: this machine's service approves the group with
# a Kubernetes E4 policy of kind's issuer, the chart's DaemonSet enrolls
# and becomes ready, pods read and are refused (K-A), images pulled from a
# registry beside the cluster (registry:2 on kind's network, IMAGE pushed
# under four tags) are served or refused by a grant by image signature,
# mount through the CSI driver (K-B); then test/sidecar_kind_test.dart: the chart's sidecar
# example enrolls per pod and serves its application, its start timed, a
# member gone stale removed (K-C); then test/sync_kind_test.dart: the
# chart's sync controller writes labelled Secrets, a production secret only
# under the approvers' exception (K-D); then, in a second cluster with
# three workers, test/group_update_kind_test.dart: the DaemonSet updated
# from the previous node image (TSM_NODE_KIND_PREVIOUS, default 0.96.0;
# skipped when it is not on this machine) to IMAGE one node at a time, the
# state migrated, the members' versions in the group file. The clusters
# and the folder
# are deleted at the end, red or green. Helm runs from its image
# (HELM_IMAGE), skopeo and socat from theirs (SKOPEO_IMAGE, SOCAT_IMAGE);
# kind and kubectl from the PATH. Demo data only.
#
# Arguments: the tom_secrets_service package folder, the chart folder
# (tom_secrets_relay/deploy/helm/tom-secrets-server) and the image.
set -u

service="${1:?the tom_secrets_service folder}"
chart="${2:?the chart folder}"
image="${3:?the image}"
helm_image="${HELM_IMAGE:-alpine/helm:3.16.4}"
skopeo_image="${SKOPEO_IMAGE:-quay.io/skopeo/stable:v1.25.1}"
socat_image="${SOCAT_IMAGE:-alpine/socat:1.8.0.3}"
cluster="tsm-node-$$"
work="$(cd "$service" && pwd -P)/.dart_tool/node-kind-$$"
other="${image%:*}:other-$$"
registry="tsm-registry-$$"
# The rolling update (protocol.md 6.31): a second cluster with three
# workers, the DaemonSet updated from the previous node image to IMAGE.
previous="${TSM_NODE_KIND_PREVIOUS:-ghcr.io/al-the-bear/tom-secrets-node:0.96.0}"
ucluster="tsm-update-$$"

cleanup() {
  # TSM_NODE_KIND_KEEP=1 keeps a red run's cluster for a look (deleted by
  # `kind delete cluster --name <cluster>`).
  if [ "${TSM_NODE_KIND_KEEP:-}" = 1 ] && [ "${status:-0}" -ne 0 ]; then
    echo "kept: kind cluster $cluster, KUBECONFIG=$work/kubeconfig"
    return
  fi
  kind delete cluster --name "$cluster" --kubeconfig "$work/kubeconfig" \
    >/dev/null 2>&1
  kind delete cluster --name "$ucluster" --kubeconfig "$work/kubeconfig-update" \
    >/dev/null 2>&1
  docker rm -fv "$registry" "$registry-fwd" >/dev/null 2>&1
  docker network rm "$registry" >/dev/null 2>&1
  docker rmi "$other" >/dev/null 2>&1
  for t in a b c d; do
    docker rmi "tsm-node-kind-$$:$t" >/dev/null 2>&1
  done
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

echo "== a registry beside the cluster"
# registry:2 without authentication on a network of the run; the cluster
# reaches it as $registry:5000 on kind's network, this machine (the test's
# reads and pushes of signatures) through a forwarder on this machine's
# loopback: a container on kind's network (dual-stack) loses its published
# ports on Docker Desktop, so the registry publishes none.
docker network create "$registry" >/dev/null \
  && docker run -d --name "$registry" --network "$registry" registry:2 \
    >/dev/null \
  && docker run -d --name "$registry-fwd" --network "$registry" \
    -p 127.0.0.1::5000 "$socat_image" \
    tcp-listen:5000,fork,reuseaddr "tcp:$registry:5000" >/dev/null \
  || { echo "FAIL: the registry"; exit 1; }
port="$(docker port "$registry-fwd" 5000/tcp | head -n 1 | sed 's/.*://')"
for t in a b c d; do
  printf 'FROM %s\nLABEL org.tom.variant=%s\n' "$image" "$t" \
    | docker build -q -t "tsm-node-kind-$$:$t" - >/dev/null \
    || { echo "FAIL: the variant $t"; exit 1; }
done

echo "== kind cluster $cluster"
# The run's own kubeconfig: the user's current context stays as it is.
export KUBECONFIG="$work/kubeconfig"
cat > "$work/kind.yaml" <<KIND
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
containerdConfigPatches:
  - |-
    [plugins."io.containerd.grpc.v1.cri".registry]
      config_path = "/etc/containerd/certs.d"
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
# The registry on kind's network, pulled from over plain HTTP.
docker network connect kind "$registry" \
  || { echo "FAIL: the registry on kind's network"; exit 1; }
for node in $(kind get nodes --name "$cluster"); do
  docker exec "$node" sh -c "mkdir -p '/etc/containerd/certs.d/$registry:5000' \
    && printf '[host.\"http://$registry:5000\"]\n' \
      > '/etc/containerd/certs.d/$registry:5000/hosts.toml'" \
    || { echo "FAIL: containerd's registry host on $node"; exit 1; }
done
# The image under four tags, copied in by skopeo on kind's network (Docker
# Desktop's daemon runs in a VM and cannot push to this machine's
# loopback).
for t in a b c d; do
  docker save "tsm-node-kind-$$:$t" -o "$work/push-$t.tar" \
    && docker run --rm --network kind -v "$work":/w:ro "$skopeo_image" \
      copy -q --dest-tls-verify=false "docker-archive:/w/push-$t.tar" \
      "docker://$registry:5000/tsm-node:$t" \
    && rm -f "$work/push-$t.tar" \
    || { echo "FAIL: pushing tsm-node:$t"; exit 1; }
done

echo "== the end-to-end test"
cd "$service" || exit 1
TSM_NODE_KIND_IMAGE="$image" TSM_NODE_KIND_OTHER_IMAGE="$other" \
  TSM_NODE_KIND_SHARE="$share" TSM_NODE_KIND_CHART="$chart" \
  TSM_NODE_KIND_REGISTRY="127.0.0.1:$port" \
  TSM_NODE_KIND_CLUSTER_REGISTRY="$registry:5000" \
  HELM_IMAGE="$helm_image" \
  dart test test/node_kind_test.dart test/sidecar_kind_test.dart \
  test/sync_kind_test.dart -j 1 \
  --reporter expanded
status=$?

if [ "$status" -eq 0 ]; then
  echo "== the rolling update: three workers, $previous to $image"
  if docker image inspect "$previous" >/dev/null 2>&1; then
    mkdir -p "$work/ushare" || exit 1
    ushare="$(cd "$work/ushare" && pwd -P)"
    cat > "$work/kind-update.yaml" <<KIND
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes:
  - role: control-plane
  - role: worker
    extraMounts: [{hostPath: $ushare, containerPath: $ushare}]
  - role: worker
    extraMounts: [{hostPath: $ushare, containerPath: $ushare}]
  - role: worker
    extraMounts: [{hostPath: $ushare, containerPath: $ushare}]
KIND
    kind create cluster --name "$ucluster" --config "$work/kind-update.yaml" \
      --kubeconfig "$work/kubeconfig-update" --wait 240s >/dev/null \
      || { echo "FAIL: kind create cluster (update)"; exit 1; }
    for i in "$image" "$previous"; do
      kind load docker-image "$i" --name "$ucluster" >/dev/null \
        || { echo "FAIL: kind load docker-image $i (update)"; exit 1; }
    done
    KUBECONFIG="$work/kubeconfig-update" \
      TSM_NODE_UPDATE_KIND_PREVIOUS="$previous" \
      TSM_NODE_UPDATE_KIND_IMAGE="$image" TSM_NODE_KIND_SHARE="$ushare" \
      TSM_NODE_KIND_CHART="$chart" HELM_IMAGE="$helm_image" \
      dart test test/group_update_kind_test.dart --reporter expanded
    status=$?
    if [ "$status" -ne 0 ]; then
      KUBECONFIG="$work/kubeconfig-update" kubectl -n tsm logs \
        -l app.kubernetes.io/component=node-service --tail=60 --prefix
      echo "FAIL: the rolling update in kind"
      exit "$status"
    fi
  else
    echo "SKIP: the rolling update: no previous node image $previous" \
      "(TSM_NODE_KIND_PREVIOUS names one)"
  fi
fi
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
echo "PASS: the node service, the sidecar, the sync and the rolling update in kind"
