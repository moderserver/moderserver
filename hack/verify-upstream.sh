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

# Verify that what upstream deploys for each platform component has not changed
# since the component chart was last compared with it. The charts are written
# by hand, so a version bump only changes the image: a new permission, argument,
# port or webhook rule upstream has to be ported by hand, and this is where it
# shows up. Once ported, hack/update-upstream.sh records the new state.

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
source "${HACK_DIR}/lib/crds.sh"
source "${HACK_DIR}/lib/upstream.sh"

log_info "Verifying the upstream manifests of the components are the ones their charts were ported from..."

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

CHANGED=0
for source in "${UPSTREAM_MANIFESTS[@]}"; do
  IFS='|' read -r component url <<< "${source}"
  version="$(component_app_version "${component}")"
  lock_file="$(upstream_lock_file "${component}")"
  if [[ ! -f "${lock_file}" ]]; then
    log_error "${component}: no upstream.lock. Compare the chart with upstream, then run hack/update-upstream.sh."
    CHANGED=$((CHANGED + 1))
    continue
  fi
  read -r locked_version locked_hash < "${lock_file}"

  render_upstream_manifest "${url}" "${version}" "${WORK_DIR}/${component}.new"
  if [[ "$(sha256sum < "${WORK_DIR}/${component}.new" | cut -d' ' -f1)" == "${locked_hash}" ]]; then
    continue
  fi

  log_error "${component} ${version}: upstream deploys something else than at ${locked_version}:"
  render_upstream_manifest "${url}" "${locked_version}" "${WORK_DIR}/${component}.old"
  diff -u --label "upstream ${locked_version}" --label "upstream ${version}" \
    "${WORK_DIR}/${component}.old" "${WORK_DIR}/${component}.new" >&2 || true
  log_error "Port these changes to platform/components/${component}, then run hack/update-upstream.sh."
  CHANGED=$((CHANGED + 1))
done

if [[ "${CHANGED}" -gt 0 ]]; then
  exit 1
fi
log_pass "Upstream deploys what every component chart was ported from."
