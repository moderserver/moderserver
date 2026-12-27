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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/../../hack/lib/common.sh"

# Popeye looks at the objects of the platform
SELECTOR="app.kubernetes.io/part-of=moderserver"

usage() {
  echo "ModerServer Conformance Suite"
  echo ""
  echo "Usage:"
  echo "  $0 --static <directory>    Run static compliance checks (hadolint, kubeconform, trivy, polaris...)"
  echo "  $0 --runtime <namespace>   Run live cluster security checks (popeye, trivy k8s)"
}

run_static_conformance() {
  local dir="$1"

  # Charts are rendered once and the manifests shared by every check below
  CONFORMANCE_RENDER_DIR=$(mktemp -d)
  chmod 755 "${CONFORMANCE_RENDER_DIR}"
  export CONFORMANCE_RENDER_DIR
  # shellcheck disable=SC2064
  trap "rm -rf '${CONFORMANCE_RENDER_DIR}'" EXIT

  log_info "=========================================================="
  log_info "  Running ModerServer Static Conformance on: ${dir}"
  log_info "=========================================================="

  "${SCRIPT_DIR}/static/verify-image-hadolint.sh" "${dir}"
  "${SCRIPT_DIR}/static/verify-image-trivy.sh" "${dir}"
  "${SCRIPT_DIR}/static/verify-charts-helm-lint.sh" "${dir}"
  "${SCRIPT_DIR}/static/verify-charts-kubeconform.sh" "${dir}"
  "${SCRIPT_DIR}/static/verify-charts-kube-linter.sh" "${dir}"
  "${SCRIPT_DIR}/static/verify-charts-polaris.sh" "${dir}"
  "${SCRIPT_DIR}/static/verify-charts-kubescape.sh" "${dir}"
  "${SCRIPT_DIR}/static/verify-charts-trivy.sh" "${dir}"

  log_pass "Static Conformance PASSED for: ${dir}"
}

run_runtime_conformance() {
  local ns="$1"
  log_info "=========================================================="
  log_info "  Running ModerServer Runtime Conformance on ns: ${ns}"
  log_info "=========================================================="

  "${SCRIPT_DIR}/runtime/verify-runtime-popeye.sh" "${ns}" "${SELECTOR}"
  "${SCRIPT_DIR}/runtime/verify-runtime-trivy.sh" "${ns}"

  log_pass "Runtime Conformance PASSED on namespace: ${ns}"
}

if [[ $# -ne 2 ]]; then
  usage
  exit 1
fi
case "$1" in
  --static)
    run_static_conformance "$2"
    ;;
  --runtime)
    run_runtime_conformance "$2"
    ;;
  *)
    usage
    exit 1
    ;;
esac
