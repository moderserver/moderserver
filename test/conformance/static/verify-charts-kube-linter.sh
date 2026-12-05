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

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../hack" && pwd)/lib/common.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

require_tool kube-linter

TARGET_DIR="${1:-.}"
KUBE_LINTER_CONFIG="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/kube-linter.yaml"

log_info "[Conformance:Static] Auditing manifest best practices with kube-linter..."

render_charts "${TARGET_DIR}"
if [[ ${#MANIFESTS[@]} -eq 0 ]]; then
  log_info "No Helm chart found in ${TARGET_DIR}, skipping."
  exit 0
fi

for MANIFEST in "${MANIFESTS[@]}"; do
  kube-linter lint --config "${KUBE_LINTER_CONFIG}" "${MANIFEST}"
done

log_pass "kube-linter verification verified."
