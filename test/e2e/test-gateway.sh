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

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

# The platform serves no application by itself: the test routes one of its own,
# under the domain of the server
DOMAIN=$(server_domain)
HOST="e2e.${DOMAIN}"
APP_NAMESPACE="e2e-gateway"

echo "--> [E2E] Verifying platform gateway routing and TLS..."

# 1. The Gateway is programmed and served by a running gateway pod
kubectl wait --for=condition=Programmed gateway/moderserver-gateway -n gateway --timeout=120s >/dev/null
GATEWAY_READY=$(kubectl get pods -n gateway -l app.kubernetes.io/component=gateway \
  -o jsonpath='{range .items[*]}{.status.containerStatuses[0].ready}{"\n"}{end}' | grep -c true || true)
if [ "${GATEWAY_READY}" -lt 1 ]; then
  echo "FAIL: Gateway reports Programmed but has no ready gateway pod." >&2
  kubectl get pods -n gateway -o wide >&2 || true
  exit 1
fi
echo "    [PASS] Gateway is programmed and its pod is running."

ROOT_CA=$(mktemp)
COOKIES=$(mktemp)
trap 'rm -f "${ROOT_CA}" "${COOKIES}"; kubectl delete namespace "${APP_NAMESPACE}" --ignore-not-found=true --wait=false >/dev/null 2>&1 || true' EXIT
kubectl delete namespace "${APP_NAMESPACE}" --ignore-not-found=true >/dev/null 2>&1
kubectl create namespace "${APP_NAMESPACE}" >/dev/null
test_application "${APP_NAMESPACE}" "${HOST}" | kubectl apply -f - >/dev/null

# 2. The certificate of the root CA, which a device has to trust
save_root_ca

# 3. The login page accepts the first user with the password set at
# installation, and no other
AUTH_HOST="auth.${DOMAIN}"
REFUSED_CODE="$(log_in admin "not-the-password" "${COOKIES}" || true)"
LOGIN_CODE="$(log_in admin "$(admin_password)" "${COOKIES}" || true)"
if [ "${LOGIN_CODE}" != "200" ] || [ "${REFUSED_CODE}" != "401" ]; then
  echo "FAIL: https://${AUTH_HOST} returned '${LOGIN_CODE}' for the password set at installation and '${REFUSED_CODE}' for another (expected 200 and 401)." >&2
  exit 1
fi
echo "    [PASS] The first user logs in on https://${AUTH_HOST} with the password set at installation."

# 4. HTTPS on the node's port 443 reaches an application through its HTTPRoute,
# with a certificate that a device trusting the root CA accepts. The first
# user is an administrator, who reaches every address once logged in.
HTTPS_CODE=""
for _ in $(seq 1 30); do
  HTTPS_CODE=$(request -o /dev/null -w '%{http_code}' -b "${COOKIES}" "https://${HOST}/" || true)
  if [ "${HTTPS_CODE}" = "200" ]; then
    break
  fi
  sleep 3
done
if [ "${HTTPS_CODE}" != "200" ]; then
  echo "FAIL: https://${HOST}/ returned '${HTTPS_CODE}' through the gateway to the administrator (expected 200 with a certificate of the root CA)." >&2
  exit 1
fi
echo "    [PASS] https://${HOST} is served on port 443 with a certificate of the root CA."

# 5. Plain HTTP is never served: port 80 redirects to HTTPS
HTTP_RESULT=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' --max-time 5 \
  --connect-to "::${GATEWAY_ADDRESS}:${GATEWAY_HTTP_PORT}" "http://${HOST}/" || true)
case "${HTTP_RESULT}" in
  "301 https://${HOST}"*) ;;
  *)
    echo "FAIL: http://${HOST}/ returned '${HTTP_RESULT}' (expected a 301 redirect to https)." >&2
    exit 1
    ;;
esac
echo "    [PASS] Plain HTTP on port 80 redirects to HTTPS."

# 6. The gateway can be updated: its pod holds the node's ports 80 and 443,
# so a rollout only completes if the old pod is stopped before the new one starts
GATEWAY=$(kubectl get deployment -n gateway -l app.kubernetes.io/component=gateway -o name)
kubectl rollout restart -n gateway "${GATEWAY}" >/dev/null
if ! kubectl rollout status -n gateway "${GATEWAY}" --timeout=120s >/dev/null; then
  echo "FAIL: the gateway did not complete a rollout." >&2
  kubectl get pods -n gateway -o wide >&2 || true
  exit 1
fi
echo "    [PASS] The gateway completes a rollout."

echo "--> [PASS] Gateway routing and TLS validation succeeded."
