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

# Upgrades of the platform components. A server follows the released versions:
#   1. the working tree is released as a new version, with its images
#      (IMAGES_DIR): the server moves to it by itself;
#   2. a version with a component that cannot start is released: that component
#      returns to its previous working release, and the others stay ready;
#   3. the next version repairs it: the server moves on.
# An application installed before the upgrades keeps running and is served
# through all of them.
#
# The versions are copies of the working tree, released to the machine under
# test with hack/run-qemu.sh --release. Needs a machine started by run-qemu.sh:
# hack/test-upgrade-qemu.sh installs it from the previous released version.

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

RUN_QEMU="${CORE_ROOT}/hack/run-qemu.sh"
# The component the broken version breaks
BROKEN="dns"

echo "--> [E2E] Verifying upgrades of the platform components..."

# The test application runs an image the machine already has, whatever the
# version it was installed from
TEST_IMAGE=$(kubectl get nodes -o jsonpath='{.items[0].status.images[*].names[*]}' | tr ' ' '\n' | awk '/^docker.io\/library\/alpine:/ && !found {print; found = 1}')

WORK=$(mktemp -d)
ROOT_CA="${WORK}/root-ca.pem"
APP_NAMESPACE="e2e-upgrade"
HOST="e2e-upgrade.$(server_domain)"
trap 'rm -rf "${WORK}"; kubectl delete namespace "${APP_NAMESPACE}" --ignore-not-found=true --wait=false >/dev/null 2>&1 || true' EXIT

# The application that must survive the upgrades
kubectl delete namespace "${APP_NAMESPACE}" --ignore-not-found=true >/dev/null 2>&1
kubectl create namespace "${APP_NAMESPACE}" >/dev/null
test_application "${APP_NAMESPACE}" "${HOST}" | kubectl apply -f - >/dev/null
kubectl wait pod -n "${APP_NAMESPACE}" app --for=condition=Ready --timeout=120s >/dev/null
APP_BEFORE=$(kubectl get pod -n "${APP_NAMESPACE}" app -o jsonpath='{.metadata.uid}/{.status.containerStatuses[0].restartCount}')

# application_survived <what happened>: the application is the same one, never
# restarted, and the administrator reaches it through the gateway
application_survived() {
  local now code=""
  now=$(kubectl get pod -n "${APP_NAMESPACE}" app -o jsonpath='{.metadata.uid}/{.status.containerStatuses[0].restartCount}')
  if [[ "${now}" != "${APP_BEFORE}" ]]; then
    echo "FAIL: the application was replaced or restarted by $1 (pod and restarts: ${APP_BEFORE} before, ${now} after)." >&2
    exit 1
  fi
  save_root_ca
  for _ in $(seq 1 30); do
    if [[ "$(log_in admin "$(admin_password)" "${WORK}/cookies" || true)" == "200" ]]; then
      code=$(request -o /dev/null -w '%{http_code}' -b "${WORK}/cookies" "https://${HOST}/" || true)
      if [[ "${code}" == "200" ]]; then
        return 0
      fi
    fi
    sleep 3
  done
  echo "FAIL: after $1, https://${HOST}/ returned '${code}' to the administrator (expected 200)." >&2
  exit 1
}
application_survived "its installation"

# next_version <directory>: a copy of the working tree in <directory>, as the
# version after the newest of the one the server runs and the one of the
# working tree (its patch number raised by one)
INSTALLED=$(kubectl get gitrepository -n flux-system moderserver -o jsonpath='{.status.artifact.revision}')
INSTALLED="${INSTALLED%%@*}"
VERSION=$(printf '%s\n' "${INSTALLED#v}" "$(sed -n 's/^version: //p' "${CORE_ROOT}/platform/system/Chart.yaml")" | sort -V | tail -1)
next_version() {
  local tree="$1"
  mkdir -p "${tree}"
  (cd "${CORE_ROOT}" && git ls-files -co --exclude-standard -z |
    tar --null --ignore-failed-read -T - -cf - 2>/dev/null) | tar -xf - -C "${tree}"
  VERSION="${VERSION%.*}.$((${VERSION##*.} + 1))"
  sed -i "s/^version: .*/version: ${VERSION}/" "${tree}/platform/system/Chart.yaml"
}

# wait_for_version <version>: until the server has fetched that version
wait_for_version() {
  local revision=""
  for _ in $(seq 1 60); do
    revision=$(kubectl get gitrepository -n flux-system moderserver -o jsonpath='{.status.artifact.revision}')
    if [[ "${revision}" == "v$1@"* ]]; then
      return 0
    fi
    sleep 5
  done
  echo "FAIL: the server did not fetch version $1 (it is at ${revision})." >&2
  exit 1
}

component_image() {
  kubectl get deployment -n "${BROKEN}" "${BROKEN}" -o jsonpath='{.spec.template.spec.containers[0].image}'
}

# 1. The working tree as a new version: every release of the platform is ready at it
next_version "${WORK}/good"
"${RUN_QEMU}" --release "${WORK}/good" ${IMAGES_DIR:+"${IMAGES_DIR}"} >/dev/null
wait_for_version "${VERSION}"
"${RUN_QEMU}" --wait >/dev/null
application_survived "the upgrade from ${INSTALLED} to ${VERSION}"
echo "    [PASS] The server moved from ${INSTALLED} to the working tree, released as ${VERSION}, by itself: every component is ready at it and the application kept running."

# 2. A version whose DNS server cannot start: its image does not exist
IMAGE_BEFORE=$(component_image)
next_version "${WORK}/broken"
sed -i 's|^\( *image: \).*|\1"ghcr.io/moderserver/dns:does-not-exist"|' \
  "${WORK}/broken/platform/components/${BROKEN}/templates/deployment.yaml"
"${RUN_QEMU}" --release "${WORK}/broken" >/dev/null
wait_for_version "${VERSION}"

# Flux waits for the component (5 minutes), then rolls it back
# (a chart from Git is versioned <version>+<first 12 characters of the commit>)
COMMIT=$(kubectl get gitrepository -n flux-system moderserver -o jsonpath='{.status.artifact.revision}')
COMMIT="${COMMIT##*:}"
REMEDIATED=""
for _ in $(seq 1 120); do
  REMEDIATED=$(kubectl get helmrelease -n flux-system "${BROKEN}" \
    -o jsonpath='{.status.conditions[?(@.type=="Remediated")].status}/{.status.lastAttemptedRevision}')
  if [[ "${REMEDIATED}" == "True/"*"+${COMMIT:0:12}" ]]; then
    break
  fi
  sleep 5
done
if [[ "${REMEDIATED}" != "True/"*"+${COMMIT:0:12}" ]]; then
  echo "FAIL: the failed upgrade of ${BROKEN} to ${VERSION} was not rolled back." >&2
  kubectl get helmrelease -n flux-system "${BROKEN}" -o yaml >&2 || true
  exit 1
fi
kubectl rollout status deployment -n "${BROKEN}" "${BROKEN}" --timeout=180s >/dev/null
if [[ "$(component_image)" != "${IMAGE_BEFORE}" ]]; then
  echo "FAIL: after the rollback ${BROKEN} runs $(component_image), not its previous image ${IMAGE_BEFORE}." >&2
  exit 1
fi
echo "    [PASS] A component that cannot start in version ${VERSION} returned to its previous working release and runs again."

NOT_READY=$(kubectl get helmreleases -n flux-system \
  -o jsonpath='{range .items[*]}{.metadata.name}={.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' |
  grep -v "^${BROKEN}=" | grep -v '=True$' || true)
if [[ -n "${NOT_READY}" ]]; then
  echo "FAIL: components other than ${BROKEN} are not ready after the failed upgrade: ${NOT_READY}" >&2
  exit 1
fi
application_survived "the failed upgrade to ${VERSION}"
echo "    [PASS] Every other component is ready and the application kept running."

# 3. The next version repairs it: the server moves on
next_version "${WORK}/repaired"
"${RUN_QEMU}" --release "${WORK}/repaired" >/dev/null
wait_for_version "${VERSION}"
"${RUN_QEMU}" --wait >/dev/null
application_survived "the upgrade to ${VERSION}"
echo "    [PASS] The next version ${VERSION} repairs the component: every component is ready at it and the application kept running."

echo "--> [PASS] Upgrades and the return to a working release succeeded."
