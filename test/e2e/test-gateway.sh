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

# Where the node's ports 80/443 are reachable from the machine running the test
GATEWAY_ADDRESS="${GATEWAY_ADDRESS:-127.0.0.1}"
GATEWAY_HTTP_PORT="${GATEWAY_HTTP_PORT:-80}"
GATEWAY_HTTPS_PORT="${GATEWAY_HTTPS_PORT:-443}"
# The platform serves no application by itself: the test routes one of its own,
# under the domain of the server
DOMAIN=$(kubectl get httproute -n nginx-gateway root-ca -o jsonpath='{.spec.hostnames[0]}')
HOST="e2e.${DOMAIN}"
APP_NAMESPACE="e2e-gateway"

echo "--> [E2E] Verifying platform gateway routing and TLS..."

# 1. The Gateway is programmed and served by a running data plane
kubectl wait --for=condition=Programmed gateway/moderserver-gateway -n nginx-gateway --timeout=120s >/dev/null
DATA_PLANE_READY=$(kubectl get pods -n nginx-gateway -l gateway.networking.k8s.io/gateway-name=moderserver-gateway \
  -o jsonpath='{range .items[*]}{.status.containerStatuses[0].ready}{"\n"}{end}' | grep -c true || true)
if [ "${DATA_PLANE_READY}" -lt 1 ]; then
  echo "FAIL: Gateway reports Programmed but has no ready data plane pod." >&2
  kubectl get pods -n nginx-gateway -o wide >&2 || true
  exit 1
fi
echo "    [PASS] Gateway is programmed and its data plane is running."

ROOT_CA=$(mktemp)
trap 'rm -f "${ROOT_CA}"; kubectl delete namespace "${APP_NAMESPACE}" --ignore-not-found=true --wait=false >/dev/null 2>&1 || true' EXIT
kubectl delete namespace "${APP_NAMESPACE}" --ignore-not-found=true >/dev/null 2>&1
kubectl create namespace "${APP_NAMESPACE}" >/dev/null
kubectl apply -n "${APP_NAMESPACE}" -f - >/dev/null << EOF_APP
apiVersion: v1
kind: Pod
metadata:
  name: app
  labels: {app: e2e}
spec:
  automountServiceAccountToken: false
  securityContext: {runAsNonRoot: true, runAsUser: 1000, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: app
      image: ${TEST_IMAGE}
      command:
        - sh
        - -c
        - |
          while true; do
            printf 'HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok' | nc -l -p 8080 >/dev/null
          done
      securityContext: {readOnlyRootFilesystem: true, allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
---
apiVersion: v1
kind: Service
metadata:
  name: app
spec:
  selector: {app: e2e}
  ports:
    - port: 80
      targetPort: 8080
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: app
spec:
  parentRefs:
    - name: moderserver-gateway
      namespace: nginx-gateway
      sectionName: https
  hostnames:
    - ${HOST}
  rules:
    - backendRefs:
        - name: app
          port: 80
EOF_APP

# 2. The root CA certificate is served over plain HTTP, for devices to install
for _ in $(seq 1 30); do
  curl -sf -o "${ROOT_CA}" --max-time 5 \
    --resolve "${DOMAIN}:${GATEWAY_HTTP_PORT}:${GATEWAY_ADDRESS}" \
    "http://${DOMAIN}:${GATEWAY_HTTP_PORT}/ca.crt" || true
  if openssl x509 -in "${ROOT_CA}" -noout 2>/dev/null; then
    break
  fi
  sleep 3
done
if ! grep -q "ModerServer Root CA" <<< "$(openssl x509 -in "${ROOT_CA}" -noout -subject 2>/dev/null)"; then
  echo "FAIL: http://${DOMAIN}/ca.crt does not serve the ModerServer Root CA certificate." >&2
  exit 1
fi
echo "    [PASS] http://${DOMAIN}/ca.crt serves the root CA certificate."

# 3. HTTPS on the node's port 443 reaches an application through its HTTPRoute,
# with a certificate that a device trusting the root CA accepts
HTTPS_CODE=""
for _ in $(seq 1 30); do
  HTTPS_CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 --cacert "${ROOT_CA}" \
    --resolve "${HOST}:${GATEWAY_HTTPS_PORT}:${GATEWAY_ADDRESS}" \
    "https://${HOST}:${GATEWAY_HTTPS_PORT}/" || true)
  if [ "${HTTPS_CODE}" = "200" ]; then
    break
  fi
  sleep 3
done
if [ "${HTTPS_CODE}" != "200" ]; then
  echo "FAIL: https://${HOST}/ returned '${HTTPS_CODE}' through the gateway (expected 200 with a certificate of the root CA)." >&2
  exit 1
fi
echo "    [PASS] https://${HOST} is served on port 443 with a certificate of the root CA."

# 4. Plain HTTP is never served: port 80 redirects to HTTPS
HTTP_RESULT=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' --max-time 5 \
  --resolve "${HOST}:${GATEWAY_HTTP_PORT}:${GATEWAY_ADDRESS}" \
  "http://${HOST}:${GATEWAY_HTTP_PORT}/" || true)
case "${HTTP_RESULT}" in
  "301 https://${HOST}"*) ;;
  *)
    echo "FAIL: http://${HOST}/ returned '${HTTP_RESULT}' (expected a 301 redirect to https)." >&2
    exit 1
    ;;
esac
echo "    [PASS] Plain HTTP on port 80 redirects to HTTPS."

# 5. The login page accepts the first user with the password set at
# installation, and no other
ADMIN_PASSWORD="$(sed -n 's/^ADMIN_PASSWORD="\(.*\)"$/\1/p' "${INSTALL_CONF:-/dev/null}")"
if [ -n "${ADMIN_PASSWORD}" ]; then
  AUTH_HOST="auth.${DOMAIN}"
  login() {
    curl -s -o /dev/null -w '%{http_code}' --max-time 10 --cacert "${ROOT_CA}" \
      --resolve "${AUTH_HOST}:${GATEWAY_HTTPS_PORT}:${GATEWAY_ADDRESS}" \
      -H 'Content-Type: application/json' \
      -d "{\"username\":\"admin\",\"password\":\"$1\",\"keepMeLoggedIn\":false}" \
      "https://${AUTH_HOST}:${GATEWAY_HTTPS_PORT}/api/firstfactor" || true
  }
  LOGIN_CODE="$(login "${ADMIN_PASSWORD}")"
  REFUSED_CODE="$(login "not-the-password")"
  if [ "${LOGIN_CODE}" != "200" ] || [ "${REFUSED_CODE}" != "401" ]; then
    echo "FAIL: https://${AUTH_HOST} returned '${LOGIN_CODE}' for the password set at installation and '${REFUSED_CODE}' for another (expected 200 and 401)." >&2
    exit 1
  fi
  echo "    [PASS] The first user logs in on https://${AUTH_HOST} with the password set at installation."
fi

# 6. The data plane can be updated: its pod holds the node's ports 80 and 443,
# so a rollout only completes if the old pod is stopped before the new one starts
DATA_PLANE=$(kubectl get deployment -n nginx-gateway -l gateway.networking.k8s.io/gateway-name=moderserver-gateway -o name)
kubectl rollout restart -n nginx-gateway "${DATA_PLANE}" >/dev/null
if ! kubectl rollout status -n nginx-gateway "${DATA_PLANE}" --timeout=120s >/dev/null; then
  echo "FAIL: the gateway data plane did not complete a rollout." >&2
  kubectl get pods -n nginx-gateway -o wide >&2 || true
  exit 1
fi
echo "    [PASS] The gateway data plane completes a rollout."

echo "--> [PASS] Gateway routing and TLS validation succeeded."
