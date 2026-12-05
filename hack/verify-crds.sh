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

# Verify the CRD files of the platform components match the upstream release of
# each component's appVersion. A version bumped without its CRDs fails here;
# hack/update-crds.sh refreshes them.

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
source "${HACK_DIR}/lib/crds.sh"

log_info "Verifying component CRDs against their upstream release..."

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT
render_upstream_crds "${WORK_DIR}"

OUTDATED=0
for source in "${CRD_SOURCES[@]}"; do
  IFS='|' read -r component file _ <<< "${source}"
  if ! cmp -s "${WORK_DIR}/${component}.yaml" "${CORE_ROOT}/platform/components/${component}/${file}"; then
    log_error "${component} $(component_app_version "${component}"): ${file} differs from upstream. Run hack/update-crds.sh."
    OUTDATED=$((OUTDATED + 1))
  fi
done

if [[ "${OUTDATED}" -gt 0 ]]; then
  exit 1
fi
log_pass "CRDs match the upstream release of every component."
