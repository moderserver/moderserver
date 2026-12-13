#!/usr/bin/env bash
# Copyright 2026 ModerServer Contributors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

set -euo pipefail

KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
export KUBECONFIG

echo "--> [E2E] Verifying Kubernetes node readiness..."

# 1. Wait for at least one node to be registered by kubelet
for _ in $(seq 1 60); do
  if [ -n "$(kubectl get nodes -o jsonpath='{.items[*].metadata.name}' 2>/dev/null)" ]; then
    break
  fi
  sleep 2
done

# 2. Wait for all nodes to report Ready
kubectl wait --for=condition=Ready nodes --all --timeout=120s

# 3. Assert node details
NODE_NAME=$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}')
NODE_STATUS=$(kubectl get nodes -o jsonpath='{.items[0].status.conditions[?(@.type=="Ready")].status}')
KUBELET_VERSION=$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}')
OS_IMAGE=$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.osImage}')

if [ "${NODE_STATUS}" != "True" ]; then
  echo "FAIL: Node ${NODE_NAME} is not in Ready state." >&2
  exit 1
fi

echo "--> [PASS] Node '${NODE_NAME}' is Ready (Kubelet: ${KUBELET_VERSION}, OS: ${OS_IMAGE})"

# 4. Node metrics are served: metrics-server reaches the kubelet and the API
# server reaches metrics-server through the kube-system network policies
METRICS_OK=false
for _ in $(seq 1 40); do
  if kubectl top node "${NODE_NAME}" >/dev/null 2>&1; then
    METRICS_OK=true
    break
  fi
  sleep 3
done
if [ "${METRICS_OK}" != "true" ]; then
  echo "FAIL: node metrics are not served (kubectl top node)." >&2
  kubectl get apiservice v1beta1.metrics.k8s.io >&2 || true
  exit 1
fi
echo "--> [PASS] Node metrics are served by metrics-server."

# 5. The whole platform fits in a small memory budget. Measured before any test
# workload runs, so every pod counted here belongs to the platform.
PLATFORM_MEMORY_BUDGET_MI=512
PLATFORM_MEMORY_MI=$(kubectl top pod -A --no-headers | awk '{sub("Mi", "", $4); total += $4} END {print total + 0}')
if [ "${PLATFORM_MEMORY_MI}" -eq 0 ] || [ "${PLATFORM_MEMORY_MI}" -gt "${PLATFORM_MEMORY_BUDGET_MI}" ]; then
  echo "FAIL: the platform pods use ${PLATFORM_MEMORY_MI} Mi of memory (budget: ${PLATFORM_MEMORY_BUDGET_MI} Mi)." >&2
  kubectl top pod -A --sort-by=memory >&2 || true
  exit 1
fi
echo "--> [PASS] The platform pods use ${PLATFORM_MEMORY_MI} Mi of memory (budget: ${PLATFORM_MEMORY_BUDGET_MI} Mi)."

# 6. The node pulls an image from the ModerServer registry. Every platform
# image is pre-loaded by the installer, so nothing else exercises the path an
# update takes: name resolution, TLS trust and an anonymous pull. The image is
# an old published build, pinned by digest, that no installer contains.
PULL_IMAGE="ghcr.io/moderserver/system-upgrade-controller@sha256:a98bf9bbd6fcde5fc78e5c593d49c9b182460e54ddd6185fb51f0b33ec27c441"
kubectl delete pod e2e-image-pull --ignore-not-found=true >/dev/null
kubectl run e2e-image-pull --image="${PULL_IMAGE}" --restart=Never --command -- true >/dev/null 2>&1 || true
if ! kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/e2e-image-pull --timeout=180s >/dev/null 2>&1; then
  echo "FAIL: the node could not pull and run ${PULL_IMAGE}." >&2
  kubectl describe pod e2e-image-pull >&2 || true
  exit 1
fi
kubectl delete pod e2e-image-pull >/dev/null
echo "--> [PASS] The node pulls an image from the ModerServer registry."
