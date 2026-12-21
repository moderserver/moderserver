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

# The test image is the one build-components.sh pre-loads on the node
# (alpine:${ALPINE_VERSION}), pinned once in hack/lib/common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/hack/lib/common.sh"

KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
TEST_IMAGE="alpine:${ALPINE_VERSION}"
export KUBECONFIG

echo "--> [E2E] Verifying cluster and node security configurations..."

# 1. Test Secrets CRUD and access control
echo "    Checking Secrets management and access control..."
TEST_SECRET_NAME="e2e-secret-test"
kubectl delete secret "${TEST_SECRET_NAME}" --ignore-not-found=true >/dev/null 2>&1
kubectl create secret generic "${TEST_SECRET_NAME}" --from-literal=plaintext-token="my-super-secret-token-2026"

# Verify secret can be read back through authorized API access
RECOVERED=$(kubectl get secret "${TEST_SECRET_NAME}" -o jsonpath='{.data.plaintext-token}' | base64 -d)
if [ "${RECOVERED}" != "my-super-secret-token-2026" ]; then
  echo "FAIL: Could not retrieve secret from API." >&2
  exit 1
fi
kubectl delete secret "${TEST_SECRET_NAME}" >/dev/null 2>&1
echo "    [PASS] Secrets management verified."

# 2. Verify default ServiceAccount has no cluster permissions
echo "    Checking default ServiceAccount privilege restrictions..."
if kubectl auth can-i create pods --as=system:serviceaccount:default:default >/dev/null 2>&1; then
  echo "FAIL: Default service account has unauthorized pod creation permissions." >&2
  exit 1
fi
echo "    [PASS] Default service account permissions properly restricted."

# 3. Verify namespaces without Pod Security labels still enforce the baseline profile
echo "    Checking cluster-wide Pod Security defaults..."
if kubectl run e2e-privileged-test --image="${TEST_IMAGE}" --restart=Never --privileged -- true >/dev/null 2>&1; then
  kubectl delete pod e2e-privileged-test --ignore-not-found=true >/dev/null 2>&1
  echo "FAIL: A privileged pod was admitted in a namespace without Pod Security labels." >&2
  exit 1
fi
echo "    [PASS] Privileged pods are rejected by default."

# 4. Verify network isolation: an arbitrary pod cannot reach platform internals
echo "    Checking network isolation of platform services..."
NP_POD="e2e-netpol-check"
NP_SCRIPT='for t in source-controller.flux-system:80 moderserver-gateway-nginx.nginx-gateway:443; do if nc -w 3 -z ${t%:*} ${t#*:} 2>/dev/null; then echo "OPEN $t"; else echo "BLOCKED $t"; fi; done'
kubectl delete pod "${NP_POD}" --ignore-not-found=true >/dev/null 2>&1
kubectl run "${NP_POD}" \
  --image="${TEST_IMAGE}" \
  --restart=Never \
  --overrides='{"spec":{"automountServiceAccountToken":false,"securityContext":{"runAsNonRoot":true,"runAsUser":1000,"seccompProfile":{"type":"RuntimeDefault"}},"containers":[{"name":"check","image":"'"${TEST_IMAGE}"'","command":["sh","-c",'"$(printf '%s' "${NP_SCRIPT}" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')"'],"securityContext":{"readOnlyRootFilesystem":true,"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}}}]}}' \
  >/dev/null
if ! kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/"${NP_POD}" --timeout=120s >/dev/null; then
  echo "FAIL: Network isolation probe pod did not complete." >&2
  kubectl describe pod "${NP_POD}" >&2 || true
  kubectl delete pod "${NP_POD}" >/dev/null 2>&1 || true
  exit 1
fi
NP_RESULT=$(kubectl logs "${NP_POD}")
kubectl delete pod "${NP_POD}" >/dev/null 2>&1
EXPECTED_RESULT="BLOCKED source-controller.flux-system:80
OPEN moderserver-gateway-nginx.nginx-gateway:443"
if [ "${NP_RESULT}" != "${EXPECTED_RESULT}" ]; then
  echo "FAIL: Unexpected network reachability from an unprivileged pod:" >&2
  echo "${NP_RESULT}" >&2
  exit 1
fi
echo "    [PASS] Platform internals are isolated; only the gateway is reachable."

# 5. Verify platform pods cannot open connections they have no use for
echo "    Checking egress isolation of platform services..."
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
# <namespace>/<deployment> <host>:<port>...: what each may (OPEN) or may not reach
egress_of() {
  local workload="$1" target
  shift
  for target in "$@"; do
    if kubectl exec -n "${workload%/*}" "deployment/${workload#*/}" -- nc -w 3 -z "${target%:*}" "${target#*:}" >/dev/null 2>&1; then
      echo "OPEN ${workload} ${target}"
    else
      echo "BLOCKED ${workload} ${target}"
    fi
  done
}
EGRESS_RESULT=$(
  egress_of flux-system/source-controller "${NODE_IP}:6443" "${NODE_IP}:10250"
  egress_of flux-system/helm-controller "source-controller.flux-system:80" "${NODE_IP}:6443" "${NODE_IP}:10250"
  egress_of cert-manager/cert-manager "${NODE_IP}:6443" "${NODE_IP}:10250" "source-controller.flux-system:80"
  egress_of nginx-gateway/moderserver-gateway-nginx "${NODE_IP}:6443" "${NODE_IP}:10250"
)
EXPECTED_EGRESS="OPEN flux-system/source-controller ${NODE_IP}:6443
BLOCKED flux-system/source-controller ${NODE_IP}:10250
OPEN flux-system/helm-controller source-controller.flux-system:80
OPEN flux-system/helm-controller ${NODE_IP}:6443
BLOCKED flux-system/helm-controller ${NODE_IP}:10250
OPEN cert-manager/cert-manager ${NODE_IP}:6443
BLOCKED cert-manager/cert-manager ${NODE_IP}:10250
BLOCKED cert-manager/cert-manager source-controller.flux-system:80
BLOCKED nginx-gateway/moderserver-gateway-nginx ${NODE_IP}:6443
BLOCKED nginx-gateway/moderserver-gateway-nginx ${NODE_IP}:10250"
if [ "${EGRESS_RESULT}" != "${EXPECTED_EGRESS}" ]; then
  echo "FAIL: Unexpected egress from platform pods (expected <, found >):" >&2
  diff <(echo "${EXPECTED_EGRESS}") <(echo "${EGRESS_RESULT}") >&2 || true
  exit 1
fi
echo "    [PASS] Platform pods only reach what they need; the node and the API are closed to the others."

# The next checks read the node itself: a privileged pod enters the host
# namespaces, in a namespace that is allowed to (and that is removed afterwards).
NODE_NAMESPACE="e2e-node"
on_node() {
  kubectl exec -n "${NODE_NAMESPACE}" node-shell -- nsenter -t 1 -m -u -n -i -- "$@"
}
trap 'kubectl delete namespace "${NODE_NAMESPACE}" --ignore-not-found=true --wait=false >/dev/null 2>&1 || true' EXIT
kubectl delete namespace "${NODE_NAMESPACE}" --ignore-not-found=true >/dev/null 2>&1
kubectl create namespace "${NODE_NAMESPACE}" >/dev/null
kubectl label namespace "${NODE_NAMESPACE}" pod-security.kubernetes.io/enforce=privileged >/dev/null
kubectl run node-shell -n "${NODE_NAMESPACE}" \
  --image="${TEST_IMAGE}" \
  --restart=Never \
  --overrides='{"spec":{"hostPID":true,"containers":[{"name":"node-shell","image":"'"${TEST_IMAGE}"'","command":["sleep","600"],"securityContext":{"privileged":true}}]}}' \
  >/dev/null 2>&1
if ! kubectl wait -n "${NODE_NAMESPACE}" --for=condition=Ready pod/node-shell --timeout=120s >/dev/null; then
  echo "FAIL: Node shell pod did not start." >&2
  kubectl describe pod -n "${NODE_NAMESPACE}" node-shell >&2 || true
  exit 1
fi

# 6. Verify every kernel parameter of os/sysctl.d is in effect on the node
echo "    Checking kernel parameters..."
SYSCTL_EXPECTED=$(grep -vE '^[[:space:]]*(#|$)' "${CORE_ROOT}/os/sysctl.d/99-moderserver.conf" | sed -E 's/[[:space:]]*=[[:space:]]*/ = /')
SYSCTL_KEYS=$(sed -E 's/ = .*//' <<< "${SYSCTL_EXPECTED}")
# shellcheck disable=SC2086 # one argument per key
SYSCTL_ACTUAL=$(on_node sysctl ${SYSCTL_KEYS} 2>&1 || true)
if [ "${SYSCTL_ACTUAL}" != "${SYSCTL_EXPECTED}" ]; then
  echo "FAIL: Kernel parameters differ from os/sysctl.d/99-moderserver.conf (expected <, node >):" >&2
  diff <(echo "${SYSCTL_EXPECTED}") <(echo "${SYSCTL_ACTUAL}") >&2 || true
  exit 1
fi
echo "    [PASS] All $(wc -l <<< "${SYSCTL_EXPECTED}") kernel parameters are in effect."

# 7. Verify the host firewall drops inbound traffic by default
echo "    Checking host firewall..."
FIREWALL_RULES=$(on_node nft list table inet moderserver 2>&1 || true)
if ! grep -q "hook input priority.*policy drop" <<< "${FIREWALL_RULES}"; then
  echo "FAIL: The node does not drop inbound traffic by default: ${FIREWALL_RULES}" >&2
  exit 1
fi
if ! grep -q "hook prerouting" <<< "${FIREWALL_RULES}"; then
  echo "FAIL: Pod and Service addresses are not closed to the network on the node." >&2
  exit 1
fi
echo "    [PASS] The host firewall drops inbound traffic by default and closes the cluster ranges."

# 8. Verify the installer prepared the machine's hard disks as bulk storage
if [ -n "${EXPECTED_BULK_DISKS:-}" ]; then
  BULK_MOUNTS=$(on_node grep -c " /mnt/bulk/disk" /proc/mounts || true)
  if [ "${BULK_MOUNTS}" != "${EXPECTED_BULK_DISKS}" ]; then
    echo "FAIL: ${BULK_MOUNTS} bulk disks are mounted under /mnt/bulk (expected ${EXPECTED_BULK_DISKS})." >&2
    exit 1
  fi
  echo "    [PASS] ${BULK_MOUNTS} hard disk(s) mounted as bulk storage."
fi

# 9. Verify the node answers for the names of the applications (DNS, port 53)
APP_NAME="e2e.$(kubectl get httproute -n nginx-gateway root-ca -o jsonpath='{.spec.hostnames[0]}')"
NODE_ADDRESS=$(kubectl get node -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
NAME_ANSWER=""
for _ in $(seq 1 20); do
  NAME_ANSWER=$(on_node nslookup -type=a "${APP_NAME}" "${NODE_ADDRESS}" 2>/dev/null | sed -n 's/^Address: //p' || true)
  [ -z "${NAME_ANSWER}" ] || break
  sleep 3
done
if [ "${NAME_ANSWER}" != "${NODE_ADDRESS}" ]; then
  echo "FAIL: The node answers '${NAME_ANSWER}' for ${APP_NAME} (expected its address ${NODE_ADDRESS})." >&2
  exit 1
fi
echo "    [PASS] The node answers for the names of the applications (${APP_NAME} is ${NODE_ADDRESS})."

echo "--> [PASS] All security assertions passed."
