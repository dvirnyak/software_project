#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
IMAGE="custom-app:local"
CLUSTER="${KIND_CLUSTER_NAME:-practicum-hw3}"
K8S="$ROOT/k8s"
ISTIO="$ROOT/istio"
MON="$ROOT/monitoring"
TMP="$ROOT/.deploy-tmp"
HELM_RELEASE="kube-prometheus-stack"

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing: $1"; exit 1; }; }
need kubectl
need docker
need kind
need istioctl
need helm

ensure_cluster() {
  if ! kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
    kind create cluster --name "$CLUSTER" --config "$ROOT/kind-config.yaml"
  fi
  kubectl config use-context "kind-$CLUSTER" >/dev/null
}

istio_tag() {
  istioctl version --remote=false 2>/dev/null | awk '/client/ {print $3}' | tr -d ',' || echo "1.30.0"
}

preload_images() {
  local tag
  tag=$(istio_tag)
  for img in "docker.io/istio/pilot:${tag}" "docker.io/istio/proxyv2:${tag}"; do
    if ! docker image inspect "$img" &>/dev/null; then
      echo "pulling $img ..."
      docker pull "$img" || echo "warn: could not pull $img"
    fi
    kind load docker-image "$img" --name "$CLUSTER" 2>/dev/null || true
  done
}

install_istio() {
  if ! kubectl get ns istio-system &>/dev/null; then
    istioctl install -y --set profile=default
  fi
  kubectl wait -n istio-system --for=condition=available deployment/istiod --timeout=300s
  kubectl wait -n istio-system --for=condition=available deployment/istio-ingressgateway --timeout=300s
  kubectl label namespace default istio-injection=enabled --overwrite
}

install_prometheus() {
  helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
  helm repo update prometheus-community >/dev/null

  helm upgrade --install "$HELM_RELEASE" prometheus-community/kube-prometheus-stack \
    -n monitoring --create-namespace \
    -f "$MON/prometheus-values.yaml" \
    --wait --timeout 20m

  echo "waiting for prometheus operator..."
  kubectl wait -n monitoring --for=condition=available deployment \
    -l app.kubernetes.io/name=kube-prometheus-stack-prometheus-operator \
    --timeout=600s 2>/dev/null || \
  kubectl wait -n monitoring --for=condition=available \
    deployment/kube-prometheus-stack-operator --timeout=600s

  echo "waiting for prometheus..."
  kubectl wait -n monitoring --for=condition=ready pod \
    -l app.kubernetes.io/name=prometheus \
    --timeout=600s

  kubectl apply -f "$MON/servicemonitor.yaml"
  kubectl apply -f "$MON/podmonitor-istio.yaml"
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

apply_istio() {
  kubectl apply -f "$ISTIO/gateway.yaml"
  kubectl apply -f "$ISTIO/virtualservice.yaml"
  kubectl apply -f "$ISTIO/destinationrule-app.yaml"
  kubectl apply -f "$ISTIO/destinationrule-log.yaml"
}

wait_ready() {
  kubectl wait --for=condition=Ready pod -l app=custom-app,tier=test --timeout=120s 2>/dev/null || true
  kubectl rollout status deployment/custom-app --timeout=240s
  kubectl rollout status daemonset/log-agent --timeout=180s
  kubectl rollout status statefulset/log-store --timeout=180s
}

restart_for_sidecars() {
  kubectl rollout restart deployment/custom-app daemonset/log-agent statefulset/log-store 2>/dev/null || true
  kubectl delete pod custom-app-pod --ignore-not-found --wait=false
  kubectl apply -f "$K8S/pod.yaml"
  wait_ready
}

main() {
  ensure_cluster
  preload_images
  install_istio
  build_image

  apply_manifest "$K8S/configmap.yaml"
  apply_manifest "$K8S/pod.yaml"
  apply_manifest "$K8S/deployment.yaml"
  apply_manifest "$K8S/service.yaml"
  apply_manifest "$K8S/daemonset.yaml"
  apply_manifest "$K8S/statefulset.yaml"
  apply_manifest "$K8S/cronjob.yaml"

  restart_for_sidecars
  apply_istio
  install_prometheus

  echo "deploy ok"
  echo "  gateway:    http://127.0.0.1:8081"
  echo "  prometheus: kubectl port-forward -n monitoring svc/${HELM_RELEASE}-prometheus 9091:9090"
  kubectl get pods -A | grep -E 'custom-app|istio|prometheus|monitoring' || kubectl get pods -A
}

main "$@"
