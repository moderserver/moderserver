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

# Record what upstream deploys for each platform component at its appVersion
# (Chart.yaml) in the component's upstream.lock. Run it once the differences
# reported by hack/verify-upstream.sh are ported to the component chart: the
# new lock is the acknowledgement.

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
source "${HACK_DIR}/lib/crds.sh"
source "${HACK_DIR}/lib/upstream.sh"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

for source in "${UPSTREAM_MANIFESTS[@]}"; do
  IFS='|' read -r component url <<< "${source}"
  version="$(component_app_version "${component}")"
  lock_file="$(upstream_lock_file "${component}")"
  render_upstream_manifest "${url}" "${version}" "${WORK_DIR}/${component}"
  hash="$(sha256sum < "${WORK_DIR}/${component}" | cut -d' ' -f1)"
  if [[ -f "${lock_file}" ]] && [[ "$(cut -d' ' -f2 "${lock_file}")" == "${hash}" ]]; then
    log_info "${component} ${version}: upstream is unchanged."
  else
    echo "${version} ${hash}" > "${lock_file}"
    log_pass "${component} ${version}: upstream state recorded (upstream.lock)."
  fi
done
