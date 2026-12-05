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

# Regenerate the CRD files of the platform components from the upstream release
# that matches each component's appVersion (Chart.yaml).

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
source "${HACK_DIR}/lib/crds.sh"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT
render_upstream_crds "${WORK_DIR}"

for source in "${CRD_SOURCES[@]}"; do
  IFS='|' read -r component file _ <<< "${source}"
  target="${CORE_ROOT}/platform/components/${component}/${file}"
  if cmp -s "${WORK_DIR}/${component}.yaml" "${target}"; then
    log_info "${component} $(component_app_version "${component}"): CRDs are up to date."
  else
    cp "${WORK_DIR}/${component}.yaml" "${target}"
    log_pass "${component} $(component_app_version "${component}"): CRDs updated (${file})."
  fi
done
