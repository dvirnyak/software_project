#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
IMAGE="custom-app:local"
CLUSTER="${KIND_CLUSTER_NAME:-practicum-hw1}"
K8S="$ROOT/k8s"
TMP="$ROOT/.deploy-tmp"

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing: $1"; exit 1; }; }
need kubectl
need docker
need kind

ensure_cluster() {
  if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
    kind create cluster --name "$CLUSTER"
  fi
  kubectl cluster-info --context "kind-$CLUSTER" >/dev/null
  kubectl config use-context "kind-$CLUSTER" >/dev/null
}

build_image() {
  docker build -t "$IMAGE" "$ROOT/app"
  kind load docker-image "$IMAGE" --name "$CLUSTER"
}

config_checksum() {
  shasum -a 256 "$K8S/configmap.yaml" | awk '{print $1}' | cut -c1-16
}

apply_manifest() {
  local f="$1"
  if [[ "$f" == *deployment.yaml ]]; then
    mkdir -p "$TMP"
    sed "s/CONFIG_CHECKSUM/$(config_checksum)/" "$f" > "$TMP/deployment.yaml"
    kubectl apply -f "$TMP/deployment.yaml"
  else
    kubectl apply -f "$f"
  fi
}

wait_ready() {
  kubectl wait --for=condition=Ready pod -l app=custom-app,tier=test --timeout=120s 2>/dev/null || true
  kubectl rollout status deployment/custom-app --timeout=180s
  kubectl rollout status daemonset/log-agent --timeout=120s
  kubectl rollout status statefulset/log-store --timeout=180s
}

main() {
  ensure_cluster
  build_image

  apply_manifest "$K8S/configmap.yaml"
  apply_manifest "$K8S/pod.yaml"
  apply_manifest "$K8S/deployment.yaml"
  apply_manifest "$K8S/service.yaml"
  apply_manifest "$K8S/daemonset.yaml"
  apply_manifest "$K8S/statefulset.yaml"
  apply_manifest "$K8S/cronjob.yaml"

  wait_ready
  echo "deploy ok"
  kubectl get pods,svc,deploy,ds,sts,cronjob
}

main "$@"
