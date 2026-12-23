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

# What docs/how-it-works.md says about logging in and groups:
#   R1. A visitor who is not logged in reaches no application: they are sent to
#       the login page.
#   R2. A user outside the group of an application does not reach it: they get
#       a "no access" page.
#   R4. Installing an application creates the group of its name.
#   R5. A user reaches the applications of their groups, administrators all.
# (R3, an application is ready to use right after installation, is checked per
# application in the catalog.)

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/hack/lib/common.sh"

KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
TEST_IMAGE="alpine:${ALPINE_VERSION}"
export KUBECONFIG

GATEWAY_ADDRESS="${GATEWAY_ADDRESS:-127.0.0.1}"
GATEWAY_HTTPS_PORT="${GATEWAY_HTTPS_PORT:-443}"
DOMAIN=$(kubectl get certificate -n gateway moderserver-gateway-tls -o jsonpath='{.spec.dnsNames[1]}')
APP="e2e-app"
# The addresses as a device of the home uses them, on port 443: the port the
# gateway of the machine under test is reached on is given to request() only
APP_URL="https://${APP}.${DOMAIN}"
AUTH_URL="https://auth.${DOMAIN}"
PASSWORD="e2e-behaviour-1"

echo "--> [E2E] Verifying what docs/how-it-works.md says about logging in and groups..."

# This test registers its own application, in the place of the installed ones
if kubectl get secret -n flux-system moderserver-apps >/dev/null 2>&1; then
  echo "FAIL: applications are installed on this machine; this test needs a machine without any." >&2
  exit 1
fi

# in_directory <script> [arguments]: runs a script in the LLDAP pod, with
# "token" set to a session of its administrator
in_directory() {
  local script="$1"
  shift
  kubectl exec -n lldap deploy/lldap -- bash -c '
    token="$(jq -n --arg password "${LLDAP_LDAP_USER_PASS}" "{username: \"admin\", password: \$password}" |
      curl -s -H "Content-Type: application/json" -d @- http://localhost:17170/auth/simple/login | jq -r .token)"
    '"${script}" -- "$@"
}

# directory <GraphQL query>
directory() {
  in_directory 'jq -n --arg query "$1" "{query: \$query}" |
    curl -s -H "Authorization: Bearer ${token}" -H "Content-Type: application/json" -d @- http://localhost:17170/api/graphql' "$1"
}

WORK_DIR=$(mktemp -d)
cleanup() {
  rm -rf "${WORK_DIR:?}"
  kubectl delete namespace "${APP}" --ignore-not-found=true --wait=false >/dev/null 2>&1 || true
  kubectl delete secret -n flux-system moderserver-apps --ignore-not-found=true >/dev/null 2>&1 || true
  directory 'mutation{a:deleteUser(userId:"e2e-inside"){ok} b:deleteUser(userId:"e2e-outside"){ok}}' >/dev/null 2>&1 || true
  directory "mutation{deleteGroup(groupId:$(group_id "${APP}" 2>/dev/null)){ok}}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# Requests reach the gateway of the machine under test, whatever its address,
# and trust the root CA of the server
kubectl get clustertrustbundle moderserver-ca -o jsonpath='{.spec.trustBundle}' > "${WORK_DIR}/ca.crt"
request() {
  curl -s --max-time 10 --cacert "${WORK_DIR}/ca.crt" --connect-to "::${GATEWAY_ADDRESS}:${GATEWAY_HTTPS_PORT}" "$@"
}

group_id() {
  directory '{groups{id displayName}}' | jq -r --arg name "$1" '.data.groups[] | select(.displayName == $name) | .id'
}

# create_user <name> [group]
create_user() {
  directory "mutation{createUser(user:{id:\"$1\",email:\"$1@${DOMAIN}\"}){id}}" >/dev/null
  in_directory '/app/lldap_set_password --base-url http://localhost:17170 --token "${token}" --username "$1" --password "$2"' \
    "$1" "${PASSWORD}" >/dev/null
  if [[ -n "${2:-}" ]]; then
    directory "mutation{addUserToGroup(userId:\"$1\",groupId:$(group_id "$2")){ok}}" >/dev/null
  fi
}

# log_in <user> <password>: a session on the login page, kept in a cookie file
log_in() {
  request -o /dev/null -c "${WORK_DIR}/cookies-$1" -H 'Content-Type: application/json' \
    -d "{\"username\":\"$1\",\"password\":\"$2\",\"keepMeLoggedIn\":false}" "${AUTH_URL}/api/firstfactor"
}

# app_login <user>: where that user ends when the test application asks the
# login page to log them in
app_login() {
  request -L -o /dev/null -w '%{url_effective}' -b "${WORK_DIR}/cookies-$1" \
    "${AUTH_URL}/api/oidc/authorization?response_type=code&client_id=${APP}&scope=openid+groups&state=e2e-behaviour&redirect_uri=https%3A%2F%2F${APP}.${DOMAIN}%2Flogin"
}

# page <user>: what the gateway answers that user for the test application.
# The test application answers one connection at a time: a request that
# arrives while it starts listening again gets an error of the gateway (5xx),
# and is asked again.
page() {
  local code=""
  for _ in $(seq 1 10); do
    code=$(request -o /dev/null -w '%{http_code}' -b "${WORK_DIR}/cookies-$1" "${APP_URL}/" || true)
    if [[ "${code}" != 5* ]]; then
      break
    fi
    sleep 1
  done
  echo "${code}"
}

met() {
  echo "    [PASS] $1"
}

# The test application: a page behind the gateway, and its registration the way
# the system chart of the catalog writes it
kubectl delete namespace "${APP}" --ignore-not-found=true >/dev/null 2>&1
kubectl create namespace "${APP}" >/dev/null
kubectl apply -f - >/dev/null << EOF_APP
apiVersion: v1
kind: Secret
metadata:
  name: moderserver-apps
  namespace: flux-system
  labels:
    reconcile.fluxcd.io/watch: Enabled
stringData:
  values.yaml: |
    apps:
      ${APP}:
        redirectUri: https://${APP}.${DOMAIN}/login
        clientSecret: e2e-behaviour-client-secret
---
apiVersion: v1
kind: Pod
metadata:
  name: app
  namespace: ${APP}
  labels: {app: ${APP}}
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
  namespace: ${APP}
spec:
  selector: {app: ${APP}}
  ports:
    - port: 80
      targetPort: 8080
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: app
  namespace: ${APP}
spec:
  parentRefs:
    - name: moderserver-gateway
      namespace: gateway
      sectionName: https
  hostnames:
    - ${APP}.${DOMAIN}
  rules:
    - backendRefs:
        - name: app
          port: 80
EOF_APP

# R4. Installing an application creates the group of its name
GROUP=""
for _ in $(seq 1 60); do
  GROUP=$(group_id "${APP}" 2>/dev/null || true)
  if [[ -n "${GROUP}" ]]; then
    break
  fi
  sleep 5
done
if [[ -z "${GROUP}" ]]; then
  echo "FAIL: R4: the group ${APP} was not created after the application was registered." >&2
  kubectl get helmreleases -n flux-system lldap authelia >&2 || true
  exit 1
fi
met "R4: registering the application ${APP} created the group ${APP}."

# R5. A user reaches exactly the applications of their groups; administrators
# reach all of them
ADMIN_PASSWORD="$(kubectl exec -n lldap deploy/lldap -- printenv LLDAP_LDAP_USER_PASS)"
create_user e2e-inside "${APP}"
create_user e2e-outside
INSIDE=""
for _ in $(seq 1 60); do
  log_in e2e-inside "${PASSWORD}" || true
  INSIDE=$(app_login e2e-inside || true)
  if [[ "${INSIDE}" == *code=* ]]; then
    break
  fi
  sleep 5
done
log_in e2e-outside "${PASSWORD}"
OUTSIDE=$(app_login e2e-outside)
log_in admin "${ADMIN_PASSWORD}"
ADMIN=$(app_login admin)
if [[ "${INSIDE}" != *code=* || "${OUTSIDE}" != *error=access_denied* || "${ADMIN}" != *code=* ]]; then
  echo "FAIL: R5: the login page answered '${INSIDE}' to a member of the group, '${OUTSIDE}' to a user outside it and '${ADMIN}' to the administrator (expected a code, access_denied and a code)." >&2
  exit 1
fi
INSIDE=$(page e2e-inside)
ADMIN=$(page admin)
if [[ "${INSIDE}" != 200 || "${ADMIN}" != 200 ]]; then
  echo "FAIL: R5: ${APP_URL}/ answered '${INSIDE}' to a member of the group and '${ADMIN}' to the administrator (expected 200 and 200)." >&2
  exit 1
fi
met "R5: a member of the group ${APP} and the administrator reach the application and log in to it; the login of a user outside the group is refused."

# R1. A visitor who is not logged in reaches no application: they are sent to
# the login page. Checked on every address the server serves over HTTPS, the
# platform's and each application's; the login page itself is the one address
# that must answer them.
ADDRESSES=$(kubectl get httproute -A -o json | jq -r --arg login "auth.${DOMAIN}" \
  '.items[] | select(any(.spec.parentRefs[]; .sectionName == "https")) | .spec.hostnames[] | select(. != $login)' | sort -u)
if ! grep -qx "${APP}.${DOMAIN}" <<< "${ADDRESSES}"; then
  echo "FAIL: R1: the address of the test application is not among the addresses of the server: ${ADDRESSES}" >&2
  exit 1
fi
for ADDRESS in ${ADDRESSES}; do
  PAGE=$(request -o /dev/null -w '%{http_code} %{redirect_url}' "https://${ADDRESS}/" || true)
  if [[ "${PAGE}" != 30*"https://auth.${DOMAIN}"* ]]; then
    echo "FAIL: R1: https://${ADDRESS}/ answered '${PAGE}' to a visitor who is not logged in (expected a redirect to the login page)." >&2
    exit 1
  fi
done
met "R1: a visitor who is not logged in is sent to the login page on every address: $(echo ${ADDRESSES})."

# R2. A user who is not in the group of an application does not reach it
PAGE=$(page e2e-outside)
if [[ "${PAGE}" != 403 ]]; then
  echo "FAIL: R2: ${APP_URL}/ answered '${PAGE}' to a user outside the group (expected 403)." >&2
  exit 1
fi
met "R2: a user outside the group ${APP} does not reach the application."

echo "--> [PASS] Behaviour checks done."
