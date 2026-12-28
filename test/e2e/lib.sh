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

# Shared by the E2E tests: the cluster and the gateway of the machine under
# test, and what several tests need from it.

# The test image is the one build-components.sh pre-loads on the node
# (alpine:${ALPINE_VERSION}), pinned once in hack/lib/common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/hack/lib/common.sh"
TEST_IMAGE="alpine:${ALPINE_VERSION}"

KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
export KUBECONFIG

# Where the node's ports 80/443 are reachable from the machine running the test
GATEWAY_ADDRESS="${GATEWAY_ADDRESS:-127.0.0.1}"
GATEWAY_HTTP_PORT="${GATEWAY_HTTP_PORT:-80}"
GATEWAY_HTTPS_PORT="${GATEWAY_HTTPS_PORT:-443}"

# server_domain: the domain of the server (the gateway certificate names
# "*.<domain>", then the domain itself)
server_domain() {
  kubectl get certificate -n gateway moderserver-gateway-tls -o jsonpath='{.spec.dnsNames[1]}'
}

# admin_password: the password of the first user, the one set at installation
admin_password() {
  local password
  password="$(sed -n 's/^ADMIN_PASSWORD="\(.*\)"$/\1/p' "${INSTALL_CONF:-/dev/null}")"
  if [[ -z "${password}" ]]; then
    # A machine installed without a configuration: the password it runs with
    password="$(kubectl exec -n lldap deploy/lldap -- printenv LLDAP_LDAP_USER_PASS)"
  fi
  echo "${password}"
}

# request <curl arguments>: a request to the gateway of the machine under test,
# whatever its address, with the addresses a device of the home uses (port 443)
# and trusting the root CA of the server, saved in ${ROOT_CA} by save_root_ca
save_root_ca() {
  kubectl get clustertrustbundle moderserver-ca -o jsonpath='{.spec.trustBundle}' > "${ROOT_CA}"
}
request() {
  curl -s --max-time 10 --cacert "${ROOT_CA}" --connect-to "::${GATEWAY_ADDRESS}:${GATEWAY_HTTPS_PORT}" "$@"
}

# log_in <user> <password> <cookie file>: asks the login page for a session,
# kept in the cookie file; prints the HTTP code of its answer
log_in() {
  request -o /dev/null -w '%{http_code}' -c "$3" -H 'Content-Type: application/json' \
    -d "{\"username\":\"$1\",\"password\":\"$2\",\"keepMeLoggedIn\":false}" \
    "https://auth.$(server_domain)/api/firstfactor"
}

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

# group_id <name>: the number of that group in the directory, empty when it does not exist
group_id() {
  directory '{groups{id displayName}}' | jq -r --arg name "$1" '.data.groups[] | select(.displayName == $name) | .id'
}

# create_user <name> [group]: a user of the server with the password ${PASSWORD}
create_user() {
  directory "mutation{createUser(user:{id:\"$1\",email:\"$1@$(server_domain)\"}){id}}" >/dev/null
  in_directory '/app/lldap_set_password --base-url http://localhost:17170 --token "${token}" --username "$1" --password "$2"' \
    "$1" "${PASSWORD}" >/dev/null
  if [[ -n "${2:-}" ]]; then
    directory "mutation{addUserToGroup(userId:\"$1\",groupId:$(group_id "$2")){ok}}" >/dev/null
  fi
}

# test_application <namespace> <host>: the manifests of a page behind the
# gateway. It answers one connection at a time: a request that arrives while it
# starts listening again gets an error of the gateway (5xx).
test_application() {
  cat << EOF_APP
apiVersion: v1
kind: Pod
metadata:
  name: app
  namespace: $1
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
  namespace: $1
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
  namespace: $1
spec:
  parentRefs:
    - name: moderserver-gateway
      namespace: gateway
      sectionName: https
  hostnames:
    - $2
  rules:
    - backendRefs:
        - name: app
          port: 80
EOF_APP
}
